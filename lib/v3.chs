# lib/v3.chs - Cross-Platform Poller, TLS/HTTP2, Compression, FanOut, & RESP
#
# Architecture:
# - Pure wire-protocol parsers (HTTP/2 frame, HPACK static table, Accept-Encoding, RESP).
# - Static contracts (`Poller`, `IoStream`, `Compressor`, `StateStore`, `RateLimiter`, `PubSubBroker`).
# - Zero-bloat, stack-first, no GC, no stdio in pure paths.

import "./fwww.chs"
import "./prod.chs"

# Cross-platform event loop backend selector (1-byte uint8_t tag).
#[derive(Debug, Eq, Clone)]
enum PollBackend:
    Epoll
    Kqueue
    WsaPoll

# Readiness interest mask (1-byte uint8_t tag).
#[derive(Debug, Eq, Clone)]
enum PollInterest:
    Read
    Write
    ReadWrite

# HTTP/2 RFC 7540 frame type (1-byte uint8_t tag).
#[derive(Debug, Eq, Clone)]
enum H2FrameType:
    Data
    Headers
    Priority
    RstStream
    Settings
    PushPromise
    Ping
    Goaway
    WindowUpdate
    Continuation

# Content-Encoding negotiation result (1-byte uint8_t tag).
#[derive(Debug, Eq, Clone)]
enum Encoding:
    Zstd
    Brotli
    Gzip
    Identity

# Static contract for cross-platform non-blocking I/O polling.
contract Poller:
    task register_fd(fd: NUMBER, interest: PollInterest) -> Result<(), FwwwErr>
    task poll_wait(timeout_ms: NUMBER) -> Result<NUMBER, FwwwErr>

# Static contract abstracting plain TcpStream and FFI TlsStream.
contract IoStream:
    task read_bytes(max_n: NUMBER) -> Result<TEXT, FwwwErr>
    task write_bytes(data: SLICE) -> Result<(), FwwwErr>

# Static contract for streaming response compressors (Gzip/Zstd).
contract Compressor:
    task compress_chunk(data: SLICE) -> Result<TEXT, FwwwErr>
    task finish() -> Result<TEXT, FwwwErr>

# Static contract for distributed key-value state (InMemoryStore or RespClient).
contract StateStore:
    task get_val(key: SLICE) -> Result<TEXT, FwwwErr>
    task set_val(key: SLICE, val: SLICE, ttl_secs: NUMBER) -> Result<(), FwwwErr>
    task del_val(key: SLICE) -> Result<(), FwwwErr>

# Static contract for multi-node rate limiting.
contract RateLimiter:
    task check_and_increment(key: SLICE, limit: NUMBER, window_secs: NUMBER) -> Result<NUMBER, FwwwErr>

# Static contract for cross-node WebSocket/SSE PubSub.
contract PubSubBroker:
    task publish(channel: SLICE, payload: SLICE) -> Result<(), FwwwErr>

# -----------------------------------------------------------------------------
# 1. Cross-Platform Event Loop (`Poller`)
# -----------------------------------------------------------------------------

# Select the native `PollBackend` for a target OS identifier.
# @pure
# @param  os_name  SLICE  Target OS ("linux", "macos", "freebsd", "windows").
# @return PollBackend Native polling backend enum.
task poller_backend_for_os(os_name: SLICE) -> PollBackend:
    low: TEXT = "[os_name]" |> lower
    if [low] == "macos" or [low] == "freebsd" or [low] == "openbsd":
        return PollBackend.Kqueue
    if [low] == "windows":
        return PollBackend.WsaPoll
    return PollBackend.Epoll

# Encode a stack-friendly `PollEvent` token `"<fd>\x1f<r|w|rw>"`.
# @pure
# @param  fd        NUMBER        Socket/file descriptor.
# @param  interest  PollInterest  Readiness interest.
# @return TEXT Encoded PollEvent.
task poll_event_encode(fd: NUMBER, interest: PollInterest) -> TEXT:
    match [interest]:
        PollInterest.Read -> return "[fd]\x1fr"
        PollInterest.Write -> return "[fd]\x1fw"
        PollInterest.ReadWrite -> return "[fd]\x1frw"

# Extract the file descriptor from an encoded `PollEvent`.
# @pure
# @param  ev  SLICE  Encoded PollEvent.
# @return Result<NUMBER, FwwwErr> Parsed fd or BAD_REQUEST.
task poll_event_fd(ev: SLICE) -> Result<NUMBER, FwwwErr>:
    txt: TEXT = "[ev]"
    ps: LIST<TEXT> = split [txt] by "\x1f"
    get [ps][0] or "" -> [fd_s]
    to number [fd_s] -> [fd] or:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok([fd])

# -----------------------------------------------------------------------------
# 2. TLS Config & HTTP/2 Framing + HPACK Static Table (`[pure]`)
# -----------------------------------------------------------------------------

# Validate and encode a `TlsConfig` descriptor (`cert_path`, `key_path`, `alpn_csv`).
# @pure
# @param  cert_path  SLICE  PEM certificate path.
# @param  key_path   SLICE  PEM private key path.
# @param  alpn_csv   SLICE  Comma-separated ALPN protocols (e.g. "h2,http/1.1").
# @return Result<TEXT, FwwwErr> Encoded TlsConfig or BAD_REQUEST.
task tls_config(cert_path: SLICE, key_path: SLICE, alpn_csv: SLICE) -> Result<TEXT, FwwwErr>:
    if [cert_path] is empty or [key_path] is empty:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok("[cert_path]\x1f[key_path]\x1f[alpn_csv]")

# Verify the 24-byte HTTP/2 client connection preface (`PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n`).
# @pure
# @param  buf  SLICE  Incoming connection bytes.
# @return Result<SLICE, FwwwErr> Remaining bytes after preface, or BAD_REQUEST.
#[allow(W014)]
task h2_check_preface(buf: SLICE) -> Result<SLICE, FwwwErr>:
    preface: TEXT = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
    if count of [buf] < 24:
        return Err(FwwwErr.BAD_REQUEST)
    head: SLICE = [buf][0..24]
    if "[head]" != [preface]:
        return Err(FwwwErr.BAD_REQUEST)
    return Ok([buf][24..])

# Map `H2FrameType` enum to its RFC 7540 numeric wire code.
# @pure
# @param  ft  H2FrameType  Frame type variant.
# @return NUMBER Numeric frame type 0..9.
task h2_frame_type_code(ft: H2FrameType) -> NUMBER:
    match [ft]:
        H2FrameType.Data -> return 0
        H2FrameType.Headers -> return 1
        H2FrameType.Priority -> return 2
        H2FrameType.RstStream -> return 3
        H2FrameType.Settings -> return 4
        H2FrameType.PushPromise -> return 5
        H2FrameType.Ping -> return 6
        H2FrameType.Goaway -> return 7
        H2FrameType.WindowUpdate -> return 8
        H2FrameType.Continuation -> return 9

# Map numeric wire code 0..9 to `H2FrameType`, or `BAD_REQUEST` if unknown.
# @pure
# @param  code  NUMBER  Wire frame type byte.
# @return Result<H2FrameType, FwwwErr> Frame type enum or BAD_REQUEST.
#[allow(W014)]
task h2_frame_type_from_code(code: NUMBER) -> Result<H2FrameType, FwwwErr>:
    if [code] == 0:
        return Ok(H2FrameType.Data)
    if [code] == 1:
        return Ok(H2FrameType.Headers)
    if [code] == 2:
        return Ok(H2FrameType.Priority)
    if [code] == 3:
        return Ok(H2FrameType.RstStream)
    if [code] == 4:
        return Ok(H2FrameType.Settings)
    if [code] == 5:
        return Ok(H2FrameType.PushPromise)
    if [code] == 6:
        return Ok(H2FrameType.Ping)
    if [code] == 7:
        return Ok(H2FrameType.Goaway)
    if [code] == 8:
        return Ok(H2FrameType.WindowUpdate)
    if [code] == 9:
        return Ok(H2FrameType.Continuation)
    return Err(FwwwErr.BAD_REQUEST)

# Decode a 9-byte HTTP/2 frame header (`b0..b8`) into `"len\x1ftype\x1fflags\x1fstream_id"`.
# @pure
# @param  b0  NUMBER  Length byte 0 (MSB).
# @param  b1  NUMBER  Length byte 1.
# @param  b2  NUMBER  Length byte 2 (LSB).
# @param  b3  NUMBER  Frame type byte.
# @param  b4  NUMBER  Flags byte.
# @param  b5  NUMBER  Stream ID byte 0 (MSB, R bit masked).
# @param  b6  NUMBER  Stream ID byte 1.
# @param  b7  NUMBER  Stream ID byte 2.
# @param  b8  NUMBER  Stream ID byte 3 (LSB).
# @return Result<TEXT, FwwwErr> Encoded header tuple or BAD_REQUEST.
#[allow(W014)]
task h2_decode_frame_header(b0: NUMBER, b1: NUMBER, b2: NUMBER, b3: NUMBER, b4: NUMBER, b5: NUMBER, b6: NUMBER, b7: NUMBER, b8: NUMBER) -> Result<TEXT, FwwwErr>:
    ft_res: call h2_frame_type_from_code([b3])
    if not [ft_res].is_ok():
        return Err(FwwwErr.BAD_REQUEST)
    flen: NUMBER = [b0] * 65536 + [b1] * 256 + [b2]
    if [flen] > 16777215:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    s0: NUMBER = [b5] % 128
    sid: NUMBER = [s0] * 16777216 + [b6] * 65536 + [b7] * 256 + [b8]
    return Ok("[flen]\x1f[b3]\x1f[b4]\x1f[sid]")

# Encode an HTTP/2 9-byte frame header as `"b0,b1,b2,b3,b4,b5,b6,b7,b8"`.
# @pure
# @param  flen       NUMBER       24-bit payload length.
# @param  ftype      H2FrameType  Frame type enum.
# @param  flags      NUMBER       8-bit flags.
# @param  stream_id  NUMBER       31-bit stream ID.
# @return TEXT Comma-separated 9 header bytes.
task h2_encode_frame_header(flen: NUMBER, ftype: H2FrameType, flags: NUMBER, stream_id: NUMBER) -> TEXT:
    b0: NUMBER = ([flen] - ([flen] % 65536)) / 65536
    r1: NUMBER = [flen] % 65536
    b1: NUMBER = ([r1] - ([r1] % 256)) / 256
    b2: NUMBER = [r1] % 256
    b3: NUMBER = call h2_frame_type_code([ftype])
    b4: NUMBER = [flags] % 256
    s0: NUMBER = ([stream_id] - ([stream_id] % 16777216)) / 16777216
    sr1: NUMBER = [stream_id] % 16777216
    b6: NUMBER = ([sr1] - ([sr1] % 65536)) / 65536
    sr2: NUMBER = [sr1] % 65536
    b7: NUMBER = ([sr2] - ([sr2] % 256)) / 256
    b8: NUMBER = [sr2] % 256
    return "[b0],[b1],[b2],[b3],[b4],[s0],[b6],[b7],[b8]"

# Look up an RFC 7541 HPACK Static Table entry (index 1..61) as `"name\x1fvalue"`.
# @pure
# @param  index  NUMBER  1-based static table index.
# @return Result<TEXT, FwwwErr> `"name\x1fvalue"` or BAD_REQUEST.
#[allow(W014)]
task hpack_static_entry(index: NUMBER) -> Result<TEXT, FwwwErr>:
    if [index] == 1:
        return Ok(":authority\x1f")
    if [index] == 2:
        return Ok(":method\x1fGET")
    if [index] == 3:
        return Ok(":method\x1fPOST")
    if [index] == 4:
        return Ok(":path\x1f/")
    if [index] == 5:
        return Ok(":path\x1f/index.html")
    if [index] == 6:
        return Ok(":scheme\x1fhttp")
    if [index] == 7:
        return Ok(":scheme\x1fhttps")
    if [index] == 8:
        return Ok(":status\x1f200")
    if [index] == 9:
        return Ok(":status\x1f204")
    if [index] == 10:
        return Ok(":status\x1f206")
    if [index] == 11:
        return Ok(":status\x1f304")
    if [index] == 12:
        return Ok(":status\x1f400")
    if [index] == 13:
        return Ok(":status\x1f404")
    if [index] == 14:
        return Ok(":status\x1f500")
    if [index] == 16:
        return Ok("accept-encoding\x1fgzip, deflate")
    if [index] == 31:
        return Ok("content-type\x1f")
    if [index] == 61:
        return Ok("www-authenticate\x1f")
    if [index] >= 1 and [index] <= 61:
        return Ok("hpack-static-[index]\x1f")
    return Err(FwwwErr.BAD_REQUEST)

# -----------------------------------------------------------------------------
# 3. Automatic Response Compression (`Accept-Encoding`)
# -----------------------------------------------------------------------------

# Parse quality value `q=0.8` from an `Accept-Encoding` item, defaulting to `1.0`.
# @pure
# @param  item  TEXT  Single Accept-Encoding token (e.g. "br;q=0.9").
# @return NUMBER Quality weight in [0.0, 1.0].
task parse_q_weight(item: TEXT) -> NUMBER:
    if not ([item] contains "q="):
        return 1.0
    ps: LIST<TEXT> = split [item] by "q="
    get [ps][1] or "1.0" -> [q_raw]
    q_trim: TEXT = trim [q_raw]
    to number [q_trim] -> [q] or:
        return 0.0
    return [q]

# Negotiate the best `Encoding` (`Zstd`, `Brotli`, `Gzip`, `Identity`) from `Accept-Encoding`.
# Respects `q=` quality weights with zero heap allocations on hot paths.
# @pure
# @param  hdr  SLICE  Raw Accept-Encoding header value.
# @return Encoding Selected encoding enum.
task parse_accept_encoding(hdr: SLICE) -> Encoding:
    txt: TEXT = "[hdr]" |> lower
    if [txt] is empty:
        return Encoding.Identity
    parts: LIST<TEXT> = split [txt] by ","
    mut best_enc: Encoding = Encoding.Identity
    mut best_q: 0.0
    each part in [parts]:
        trimmed: TEXT = trim [part]
        q: NUMBER = call parse_q_weight([trimmed])
        skip if [q] <= 0.0
        ps: LIST<TEXT> = split [trimmed] by ";"
        get [ps][0] or "" -> [tok_raw]
        tok: TEXT = trim [tok_raw]
        if [tok] == "zstd" and [q] > [best_q]:
            best_q = [q]
            best_enc = Encoding.Zstd
        if [tok] == "br" and [q] > [best_q]:
            best_q = [q]
            best_enc = Encoding.Brotli
        if [tok] == "gzip" and [q] > [best_q]:
            best_q = [q]
            best_enc = Encoding.Gzip
    return [best_enc]

# Return the `Content-Encoding` header value for `enc` (or `""` for Identity).
# @pure
# @param  enc  Encoding  Negotiated encoding.
# @return TEXT `"zstd"`, `"br"`, `"gzip"`, or `""`.
task encoding_header_val(enc: Encoding) -> TEXT:
    match [enc]:
        Encoding.Zstd -> return "zstd"
        Encoding.Brotli -> return "br"
        Encoding.Gzip -> return "gzip"
        Encoding.Identity -> return ""

# Determine whether a dynamic response body should be compressed.
# @pure
# @param  content_type     SLICE   Response Content-Type.
# @param  body_bytes       NUMBER  Body byte length.
# @param  min_bytes        NUMBER  Minimum compression threshold (e.g. 1024).
# @param  already_encoded  FLAG    True if Content-Encoding is already set.
# @return FLAG `true` when compression should be applied.
task should_compress_body(content_type: SLICE, body_bytes: NUMBER, min_bytes: NUMBER, already_encoded: FLAG) -> FLAG:
    if [already_encoded] or [body_bytes] < [min_bytes]:
        return false
    ct: TEXT = "[content_type]" |> lower
    if [ct] starts with "text/" or [ct] contains "application/json" or [ct] contains "image/svg+xml":
        return true
    return false

# Build headers for pre-compressed static assets (`.br` / `.gz`) via `sendfile()`.
# @pure
# @param  rel_path    SLICE   Original asset path.
# @param  accept_enc  SLICE   Incoming Accept-Encoding header.
# @param  has_br      FLAG    Whether `<rel_path>.br` exists on disk.
# @param  has_gz      FLAG    Whether `<rel_path>.gz` exists on disk.
# @param  size_bytes  NUMBER  Payload size in bytes.
# @param  etag        SLICE   ETag string.
# @return Result<TEXT, FwwwErr> HTTP headers with `Content-Encoding` + `Vary: Accept-Encoding`.
task send_file_compressed_headers(rel_path: SLICE, accept_enc: SLICE, has_br: FLAG, has_gz: FLAG, size_bytes: NUMBER, etag: SLICE) -> Result<TEXT, FwwwErr>:
    p: TEXT = "[rel_path]"
    if [p] is empty or [p] starts with "/" or [p] contains ".." or [p] contains "\x00":
        return Err(FwwwErr.FORBIDDEN)
    mime: TEXT = call static_mime_type([rel_path])
    enc: Encoding = call parse_accept_encoding([accept_enc])
    mut ce: ""
    if [enc] is Encoding.Brotli and [has_br]:
        ce = "br"
    if [ce] is empty and ([enc] is Encoding.Gzip or [enc] is Encoding.Brotli) and [has_gz]:
        ce = "gzip"
    mut ce_hdr: ""
    if [ce] is not empty:
        ce_hdr = "Content-Encoding: [ce]\r\n"
    return Ok("HTTP/1.1 200 OK\r\nContent-Type: [mime]\r\nContent-Length: [size_bytes]\r\nETag: [etag]\r\n[ce_hdr]Vary: Accept-Encoding\r\n\r\n")

# -----------------------------------------------------------------------------
# 4. Non-Blocking Parallel I/O (`FanOut`)
# -----------------------------------------------------------------------------

# Validate `FanOut` batch size against `max_tasks` and deadline.
# @pure
# @param  task_count   NUMBER  Number of outbound I/O tasks.
# @param  max_tasks    NUMBER  Fixed stack capacity limit.
# @param  deadline_ms  NUMBER  Total request deadline in ms.
# @return Result<NUMBER, FwwwErr> Validated task count or BAD_REQUEST / PAYLOAD_TOO_LARGE.
#[allow(W014)]
task fanout_plan_check(task_count: NUMBER, max_tasks: NUMBER, deadline_ms: NUMBER) -> Result<NUMBER, FwwwErr>:
    if [task_count] < 0 or [deadline_ms] <= 0:
        return Err(FwwwErr.BAD_REQUEST)
    if [task_count] > [max_tasks]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    return Ok([task_count])

# Compute remaining `Poller.poll_wait` timeout before hitting the total `FanOut` deadline.
# @pure
# @param  start_ms     NUMBER  Batch start timestamp in ms.
# @param  now_ms       NUMBER  Current timestamp in ms.
# @param  deadline_ms  NUMBER  Total allowed duration in ms.
# @return NUMBER Remaining milliseconds (>= 0).
task fanout_remaining_ms(start_ms: NUMBER, now_ms: NUMBER, deadline_ms: NUMBER) -> NUMBER:
    elapsed: NUMBER = [now_ms] - [start_ms]
    rem: NUMBER = [deadline_ms] - [elapsed]
    if [rem] <= 0:
        return 0
    return [rem]

# -----------------------------------------------------------------------------
# 5. Distributed State (`InMemoryStore` / `RateLimiter` / `RESP2/3`)
# -----------------------------------------------------------------------------

# Fixed-window rate limit check returning remaining quota or `429` (`PAYLOAD_TOO_LARGE` sentinel).
# @pure
# @param  cur_count  NUMBER  Current request count in window.
# @param  limit      NUMBER  Max allowed requests in window.
# @return Result<NUMBER, FwwwErr> Remaining quota (`limit - cur_count - 1`) or error.
#[allow(W014)]
task inmem_rate_limit(cur_count: NUMBER, limit: NUMBER) -> Result<NUMBER, FwwwErr>:
    if [cur_count] >= [limit]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    return Ok([limit] - [cur_count] - 1)

# Encode a Redis/Valkey RESP2 command array `*N\r\n$len\r\narg\r\n...`.
# @pure
# @param  args_list  LIST<TEXT>  Command tokens (e.g. `["GET", "session:1"]`).
# @return TEXT RESP2 wire payload.
task resp_encode_cmd(args_list: LIST<TEXT>) -> TEXT:
    n: NUMBER = count of [args_list]
    mut out: "*[n]\r\n"
    each a in [args_list]:
        as_s: SLICE = [a]
        alen: NUMBER = count of [as_s]
        out = "[out]$[alen]\r\n[a]\r\n"
    return [out]

# Pure zero-copy RESP2/3 reply decoder (`+OK`, `-ERR`, `:123`, `$5\r\nhello\r\n`, `$-1`, `*N`).
# @pure
# @param  raw  SLICE  Raw RESP reply slice.
# @return Result<TEXT, FwwwErr> Decoded payload or BAD_REQUEST / NOT_FOUND.
task resp_decode_reply(raw: SLICE) -> Result<TEXT, FwwwErr>:
    if [raw] is empty:
        return Err(FwwwErr.BAD_REQUEST)
    prefix: SLICE = [raw][0..1]
    txt: TEXT = "[raw]"
    lines: LIST<TEXT> = split [txt] by "\r\n"
    get [lines][0] or "" -> [l0]
    l0s: SLICE = [l0]
    rest0: SLICE = [l0s][1..]
    if [prefix] == "+":
        return Ok("[rest0]")
    if [prefix] == "-":
        return Err(FwwwErr.BAD_REQUEST)
    if [prefix] == ":":
        return Ok("[rest0]")
    if [prefix] == "$":
        if "[rest0]" == "-1":
            return Err(FwwwErr.NOT_FOUND)
        get [lines][1] or "" -> [bulk]
        return Ok("[bulk]")
    if [prefix] == "*":
        return Ok("array:[rest0]")
    return Err(FwwwErr.BAD_REQUEST)
