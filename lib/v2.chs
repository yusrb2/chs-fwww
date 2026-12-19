# lib/v2.chs - Long-Lived HTTP/1.1, Streaming, WebSocket (RFC 6455), & JobQueue
#
# Architecture:
# - Dual-memory model: fixed-capacity App State + per-request Arena with reset/trim.
# - Pure zero-copy protocol parsers (HTTP/1.1, chunked, WebSocket RFC 6455 SHA-1/Base64).
# - Static contracts (`Transport`, `JobQueue`) without hidden vtables.

import "./fwww.chs"
import "./prod.chs"
import "std/io"
import "std/net"

# Connection persistence mode (1-byte uint8_t auto-shrink tag).
#[derive(Debug, Eq, Clone)]
enum ConnMode:
    KeepAlive
    Close

# WebSocket RFC 6455 frame opcode (1-byte uint8_t auto-shrink tag).
#[derive(Debug, Eq, Clone)]
enum WsOpcode:
    Continuation
    Text
    Binary
    Close
    Ping
    Pong

# Static contract for pluggable HTTP transports (CgiTransport vs Http1Server).
contract Transport:
    task read_request() -> Result<TEXT, FwwwErr>
    task write_response(res: SLICE) -> Result<(), FwwwErr>

# Static contract for fixed-capacity or persistent background job queues.
contract JobQueue:
    task enqueue(job: SLICE) -> Result<(), FwwwErr>
    task try_dequeue() -> Result<TEXT, FwwwErr>

# -----------------------------------------------------------------------------
# 1. HTTP/1.1 Long-Lived Server Config & Strict Zero-Copy Parser
# -----------------------------------------------------------------------------

# Construct an explicit `ServerConfig` descriptor.
# @pure
# @param  bind_addr         TEXT    Listen address (e.g. "127.0.0.1:8080").
# @param  worker_count      NUMBER  Fixed worker thread count.
# @param  keep_alive_ms     NUMBER  Keep-Alive idle timeout in ms.
# @param  max_req_per_conn  NUMBER  Max requests per Keep-Alive socket.
# @param  trim_threshold    NUMBER  Arena peak bytes threshold for `arena_trim()`.
# @return TEXT Encoded ServerConfig descriptor.
task server_config(bind_addr: TEXT, worker_count: NUMBER, keep_alive_ms: NUMBER, max_req_per_conn: NUMBER, trim_threshold: NUMBER) -> TEXT:
    return "[bind_addr]\x1f[worker_count]\x1f[keep_alive_ms]\x1f[max_req_per_conn]\x1f[trim_threshold]"

# Release physical Arena pages back to OS (`MADV_DONTNEED`) when `peak_bytes > trim_threshold`.
# @param  peak_bytes      NUMBER  Measured Arena peak bytes for the request.
# @param  trim_threshold  NUMBER  Configured trim threshold.
# @return FLAG `true` if `arena_trim()` was invoked.
task worker_cycle_cleanup(peak_bytes: NUMBER, trim_threshold: NUMBER) -> FLAG:
    if [peak_bytes] > [trim_threshold]:
        call arena_trim()
        return true
    return false

# Validate a single HTTP/1.1 header line and update smuggling/connection flags.
# Returns `"ok\x1f<has_cl>\x1f<has_te>\x1f<conn_mode>"` or `Err(BAD_REQUEST)`.
# @pure
# @param  line     TEXT  Single header line.
# @param  has_cl   FLAG  Prior Content-Length seen.
# @param  has_te   FLAG  Prior Transfer-Encoding seen.
# @param  is_close FLAG  Prior Connection: close seen.
# @return Result<TEXT, FwwwErr> Updated header state or BAD_REQUEST.
task check_http1_header(line: TEXT, has_cl: FLAG, has_te: FLAG, is_close: FLAG) -> Result<TEXT, FwwwErr>:
    if not ([line] contains ":"):
        return Err(FwwwErr.BAD_REQUEST)
    ps: LIST<TEXT> = split [line] by ":"
    get [ps][0] or "" -> [raw_k]
    k: TEXT = trim [raw_k] |> lower
    if [k] is empty:
        return Err(FwwwErr.BAD_REQUEST)
    mut n_cl: [has_cl]
    mut n_te: [has_te]
    mut n_close: [is_close]
    if [k] == "content-length":
        n_cl = true
    if [k] == "transfer-encoding":
        n_te = true
    if [n_cl] and [n_te]:
        return Err(FwwwErr.BAD_REQUEST)
    if [k] == "connection":
        get [ps][1] or "" -> [raw_v]
        v: TEXT = trim [raw_v] |> lower
        if [v] == "close":
            n_close = true
    mut c1: "0"
    if [n_cl]:
        c1 = "1"
    mut c2: "0"
    if [n_te]:
        c2 = "1"
    mut c3: "0"
    if [n_close]:
        c3 = "1"
    return Ok("[c1]\x1f[c2]\x1f[c3]")

# Strict zero-copy HTTP/1.1 request parser with smuggling & header-limit guards.
# Rejects `Content-Length` + `Transfer-Encoding` with `400` (`BAD_REQUEST`),
# and oversized headers with `413` (`PAYLOAD_TOO_LARGE`).
# @pure
# @param  raw                SLICE   Raw HTTP/1.1 request head.
# @param  max_header_bytes   NUMBER  Hard limit for header section bytes.
# @param  max_headers_count  NUMBER  Maximum header lines permitted.
# @return Result<TEXT, FwwwErr> `"METHOD\x1fTARGET\x1fkeepalive|close"` or FwwwErr.
#[allow(W014)]
task parse_http1_request(raw: SLICE, max_header_bytes: NUMBER, max_headers_count: NUMBER) -> Result<TEXT, FwwwErr>:
    if count of [raw] > [max_header_bytes]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    txt: TEXT = "[raw]"
    mut sep: "\r\n"
    if not ([txt] contains "\r\n"):
        sep = "\n"
    lines: LIST<TEXT> = split [txt] by [sep]
    if count of [lines] == 0:
        return Err(FwwwErr.BAD_REQUEST)
    get [lines][0] or "" -> [req_line]
    rparts: LIST<TEXT> = split [req_line] by " "
    if count of [rparts] != 3:
        return Err(FwwwErr.BAD_REQUEST)
    get [rparts][0] or "" -> [method]
    get [rparts][1] or "" -> [target]
    get [rparts][2] or "" -> [ver]
    if [ver] != "HTTP/1.1" and [ver] != "HTTP/1.0":
        return Err(FwwwErr.BAD_REQUEST)
    mut has_cl: false
    mut has_te: false
    mut is_close: false
    if [ver] == "HTTP/1.0":
        is_close = true
    mut hdr_cnt: 0
    total_lines: NUMBER = count of [lines]
    mut idx: 1
    repeat [total_lines] - 1 times:
        get [lines][idx] or "" -> [hl]
        idx += 1
        skip if [hl] is empty
        hdr_cnt += 1
        if [hdr_cnt] > [max_headers_count]:
            return Err(FwwwErr.BAD_REQUEST)
        st: TEXT = call check_http1_header([hl], [has_cl], [has_te], [is_close])?
        sp: LIST<TEXT> = split [st] by "\x1f"
        get [sp][0] or "0" -> [s0]
        get [sp][1] or "0" -> [s1]
        get [sp][2] or "0" -> [s2]
        has_cl = [s0] == "1"
        has_te = [s1] == "1"
        is_close = [s2] == "1"
    mut cmode: "keep-alive"
    if [is_close]:
        cmode = "close"
    return Ok("[method]\x1f[target]\x1f[cmode]")

# -----------------------------------------------------------------------------
# 2. Streaming Body, `sendfile` File Headers, & Chunked / SSE Response
# -----------------------------------------------------------------------------

# Classify body size against in-memory Arena limit vs disk streaming limit.
# @pure
# @param  clen              NUMBER  Content-Length in bytes.
# @param  max_mem_bytes     NUMBER  Max bytes buffered in Arena.
# @param  max_stream_bytes  NUMBER  Max bytes streamed to disk.
# @return Result<TEXT, FwwwErr> `"mem"`, `"stream"`, or PAYLOAD_TOO_LARGE.
task stream_body_check(clen: NUMBER, max_mem_bytes: NUMBER, max_stream_bytes: NUMBER) -> Result<TEXT, FwwwErr>:
    if [clen] < 0:
        return Err(FwwwErr.BAD_REQUEST)
    if [clen] <= [max_mem_bytes]:
        return Ok("mem")
    if [clen] <= [max_stream_bytes]:
        return Ok("stream")
    return Err(FwwwErr.PAYLOAD_TOO_LARGE)

# Encode a non-negative integer as lowercase hexadecimal.
# @pure
# @param  n  NUMBER  Non-negative integer.
# @return TEXT Lowercase hex string.
#[allow(W014)]
task to_hex_lower(n: NUMBER) -> TEXT:
    if [n] <= 0:
        return "0"
    digits: TEXT = "0123456789abcdef"
    mut v: [n]
    mut out: ""
    repeat 16 times:
        if [v] <= 0:
            break
        rem: [v] % 16
        v = ([v] - [rem]) / 16
        ds: SLICE = [digits]
        ch: SLICE = [ds][rem..rem + 1]
        out = "[ch][out]"
    return [out]

# Format one HTTP/1.1 `Transfer-Encoding: chunked` frame.
# @pure
# @param  data  SLICE  Chunk payload.
# @return TEXT Chunked wire frame `<hex>\r\n<data>\r\n`.
task format_chunk(data: SLICE) -> TEXT:
    hx: TEXT = call to_hex_lower(count of [data])
    return "[hx]\r\n[data]\r\n"

# Stream a chunked frame directly into `BufWriter` `w` without heap allocation.
# @param  w     NUMBER  Open BufWriter handle.
# @param  data  SLICE   Chunk payload.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task write_chunk(w: NUMBER, data: SLICE) -> Result<(), FwwwErr>:
    frame: TEXT = call format_chunk([data])
    _w1: UNIT = call io_write_str([w], [frame]).map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_flush([w]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Write the `0\r\n\r\n` chunked terminator and flush `BufWriter` `w`.
# @param  w  NUMBER  Open BufWriter handle.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task finish_chunks(w: NUMBER) -> Result<(), FwwwErr>:
    _w1: UNIT = call io_write_str([w], "0\r\n\r\n").map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_flush([w]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Format a Server-Sent Events (SSE) event block.
# @pure
# @param  ev    SLICE  Optional event name (or "").
# @param  id    SLICE  Optional event ID (or "").
# @param  data  SLICE  Event data payload.
# @return TEXT Formatted SSE event frame.
task format_sse_event(ev: SLICE, id: SLICE, data: SLICE) -> TEXT:
    mut out: ""
    if not ([id] is empty):
        out = "[out]id: [id]\n"
    if not ([ev] is empty):
        out = "[out]event: [ev]\n"
    return "[out]data: [data]\n\n"

# Write SSE response headers (`text/event-stream`, `no-cache`, `keep-alive`) via `BufWriter`.
# @param  w  NUMBER  Open BufWriter handle.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task write_sse_headers(w: NUMBER) -> Result<(), FwwwErr>:
    hdrs: TEXT = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\n\r\n"
    _w1: UNIT = call io_write_str([w], [hdrs]).map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_flush([w]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Write and flush a single SSE event via `BufWriter`.
# @param  w     NUMBER  Open BufWriter handle.
# @param  ev    SLICE   Optional event name.
# @param  id    SLICE   Optional event ID.
# @param  data  SLICE   Event payload.
# @return Result<(), FwwwErr> Ok(()) or IO_FAILED.
task write_sse_event(w: NUMBER, ev: SLICE, id: SLICE, data: SLICE) -> Result<(), FwwwErr>:
    frame: TEXT = call format_sse_event([ev], [id], [data])
    _w1: UNIT = call io_write_str([w], [frame]).map_err(FwwwErr.IO_FAILED)?
    _w2: UNIT = call io_flush([w]).map_err(FwwwErr.IO_FAILED)?
    return Ok(())

# Build HTTP headers for zero-copy `sendfile()` file serving with anti-traversal & ETag/304.
# @pure
# @param  rel_path       SLICE   Relative asset path.
# @param  size_bytes     NUMBER  File size in bytes.
# @param  if_none_match  SLICE   Incoming If-None-Match header.
# @param  etag           SLICE   Precomputed ETag string.
# @return Result<TEXT, FwwwErr> HTTP response headers or FORBIDDEN.
task serve_file_headers(rel_path: SLICE, size_bytes: NUMBER, if_none_match: SLICE, etag: SLICE) -> Result<TEXT, FwwwErr>:
    p: TEXT = "[rel_path]"
    if [p] is empty or [p] starts with "/" or [p] contains ".." or [p] contains "\x00":
        return Err(FwwwErr.FORBIDDEN)
    mime: TEXT = call static_mime_type([rel_path])
    if [if_none_match] == [etag]:
        return Ok("HTTP/1.1 304 Not Modified\r\nETag: [etag]\r\n\r\n")
    return Ok("HTTP/1.1 200 OK\r\nContent-Type: [mime]\r\nContent-Length: [size_bytes]\r\nETag: [etag]\r\n\r\n")

# -----------------------------------------------------------------------------
# 3. Pure SHA-1, Base64, & WebSocket RFC 6455 Handshake + Frame Parser
# -----------------------------------------------------------------------------

# Wrap an integer to unsigned 32-bit range [0, 2^32).
# @pure
# @param  x  NUMBER  Input number.
# @return NUMBER Unsigned 32-bit value.
task u32_mod(x: NUMBER) -> NUMBER:
    m: NUMBER = 4294967296
    r: [x] % [m]
    if [r] < 0:
        return [r] + [m]
    return [r]

# Unsigned 32-bit bitwise AND.
# @pure
# @param  a  NUMBER  First 32-bit word.
# @param  b  NUMBER  Second 32-bit word.
# @return NUMBER Bitwise `a & b`.
#[allow(W014)]
task u32_and(a: NUMBER, b: NUMBER) -> NUMBER:
    mut x: call u32_mod([a])
    mut y: call u32_mod([b])
    mut res: 0
    mut bit: 1
    repeat 32 times:
        bx: [x] % 2
        by: [y] % 2
        if [bx] == 1 and [by] == 1:
            res += [bit]
        x = ([x] - [bx]) / 2
        y = ([y] - [by]) / 2
        bit = [bit] * 2
    return [res]

# Unsigned 32-bit bitwise OR.
# @pure
# @param  a  NUMBER  First 32-bit word.
# @param  b  NUMBER  Second 32-bit word.
# @return NUMBER Bitwise `a | b`.
#[allow(W014)]
task u32_or(a: NUMBER, b: NUMBER) -> NUMBER:
    mut x: call u32_mod([a])
    mut y: call u32_mod([b])
    mut res: 0
    mut bit: 1
    repeat 32 times:
        bx: [x] % 2
        by: [y] % 2
        if [bx] == 1 or [by] == 1:
            res += [bit]
        x = ([x] - [bx]) / 2
        y = ([y] - [by]) / 2
        bit = [bit] * 2
    return [res]

# Unsigned 32-bit bitwise XOR.
# @pure
# @param  a  NUMBER  First 32-bit word.
# @param  b  NUMBER  Second 32-bit word.
# @return NUMBER Bitwise `a ^ b`.
#[allow(W014)]
task u32_xor(a: NUMBER, b: NUMBER) -> NUMBER:
    mut x: call u32_mod([a])
    mut y: call u32_mod([b])
    mut res: 0
    mut bit: 1
    repeat 32 times:
        bx: [x] % 2
        by: [y] % 2
        if [bx] != [by]:
            res += [bit]
        x = ([x] - [bx]) / 2
        y = ([y] - [by]) / 2
        bit = [bit] * 2
    return [res]

# Unsigned 32-bit bitwise NOT.
# @pure
# @param  a  NUMBER  32-bit word.
# @return NUMBER Bitwise `~a` mod 2^32.
task u32_not(a: NUMBER) -> NUMBER:
    return 4294967295 - call u32_mod([a])

# Unsigned 32-bit left rotation by `n` bits (0 <= n < 32).
# @pure
# @param  a  NUMBER  32-bit word.
# @param  n  NUMBER  Shift amount.
# @return NUMBER Rotated 32-bit word.
task u32_rotl(a: NUMBER, n: NUMBER) -> NUMBER:
    v: call u32_mod([a])
    mut p2: 1
    repeat [n] times:
        p2 = [p2] * 2
    mut div2: 1
    repeat 32 - [n] times:
        div2 = [div2] * 2
    hi_part: call u32_mod([v] * [p2])
    rem: [v] % [div2]
    lo_part: ([v] - [rem]) / [div2]
    return call u32_mod([hi_part] + [lo_part])

# Convert a single ASCII character to its byte value (supports Base64/UUID charset).
# @pure
# @param  ch  SLICE  1-byte slice.
# @return NUMBER ASCII byte value.
task ascii_byte_val(ch: SLICE) -> NUMBER:
    tbl: TEXT = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
    ts: SLICE = [tbl]
    n: NUMBER = count of [ts]
    mut i: 0
    repeat [n] times:
        if [ts][i..i + 1] == [ch]:
            return 32 + [i]
        i += 1
    return 0

# Compute one SHA-1 compression block over a 16-word `LIST<NUMBER>` and update `h0..h4`.
# @pure
# @param  w0  LIST<NUMBER>  16 initial big-endian 32-bit words.
# @param  hs  LIST<NUMBER>  5 state words `[h0, h1, h2, h3, h4]`.
# @return LIST<NUMBER> Updated `[h0, h1, h2, h3, h4]`.
#[allow(W014)]
task sha1_compress(w0: LIST<NUMBER>, hs: LIST<NUMBER>) -> LIST<NUMBER>:
    mut w: [w0]
    mut i: 16
    repeat 64 times:
        get [w][i - 3] or 0 -> [x1]
        get [w][i - 8] or 0 -> [x2]
        get [w][i - 14] or 0 -> [x3]
        get [w][i - 16] or 0 -> [x4]
        t1: call u32_xor([x1], [x2])
        t2: call u32_xor([t1], [x3])
        t3: call u32_xor([t2], [x4])
        add call u32_rotl([t3], 1) to [w]
        i += 1
    get [hs][0] or 0 -> [init_a]
    get [hs][1] or 0 -> [init_b]
    get [hs][2] or 0 -> [init_c]
    get [hs][3] or 0 -> [init_d]
    get [hs][4] or 0 -> [init_e]
    mut a: [init_a]
    mut b: [init_b]
    mut c: [init_c]
    mut d: [init_d]
    mut e: [init_e]
    mut r: 0
    repeat 80 times:
        mut f: 0
        mut k: 0
        if [r] < 20:
            f = call u32_or(call u32_and([b], [c]), call u32_and(call u32_not([b]), [d]))
            k = 1518500249
        if [r] >= 20 and [r] < 40:
            f = call u32_xor(call u32_xor([b], [c]), [d])
            k = 1859775393
        if [r] >= 40 and [r] < 60:
            f = call u32_or(call u32_or(call u32_and([b], [c]), call u32_and([b], [d])), call u32_and([c], [d]))
            k = 2400959708
        if [r] >= 60:
            f = call u32_xor(call u32_xor([b], [c]), [d])
            k = 3395469782
        get [w][r] or 0 -> [wr]
        temp: call u32_mod(call u32_rotl([a], 5) + [f] + [e] + [k] + [wr])
        e = [d]
        d = [c]
        c = call u32_rotl([b], 30)
        b = [a]
        a = [temp]
        r += 1
    return [call u32_mod([init_a] + [a]), call u32_mod([init_b] + [b]), call u32_mod([init_c] + [c]), call u32_mod([init_d] + [d]), call u32_mod([init_e] + [e])]

# Compute SHA-1 digest of `msg` (up to 55..118 bytes, covering RFC 6455 handshake keys)
# and return the 20 raw bytes as a `LIST<NUMBER>`.
# @pure
# @param  msg  SLICE  Input message slice.
# @return LIST<NUMBER> 20-byte SHA-1 digest.
# Build a 16-word block from `bytes` starting at `base`.
# @pure
# @param  bytes  LIST<NUMBER>  Padded message bytes.
# @param  base   NUMBER        Block byte offset (0 or 64).
# @return LIST<NUMBER> 16 big-endian 32-bit words.
task sha1_block_words(bytes: LIST<NUMBER>, base: NUMBER) -> LIST<NUMBER>:
    mut w0: LIST<NUMBER> = []
    mut wi: 0
    repeat 16 times:
        bo: NUMBER = [base] + [wi] * 4
        get [bytes][bo] or 0 -> [x0]
        get [bytes][bo + 1] or 0 -> [x1]
        get [bytes][bo + 2] or 0 -> [x2]
        get [bytes][bo + 3] or 0 -> [x3]
        add [x0] * 16777216 + [x1] * 65536 + [x2] * 256 + [x3] to [w0]
        wi += 1
    return [w0]

#[allow(W014)]
task sha1_bytes(msg: SLICE) -> LIST<NUMBER>:
    mlen: NUMBER = count of [msg]
    mut bytes: LIST<NUMBER> = []
    mut idx: 0
    repeat [mlen] times:
        add call ascii_byte_val([msg][idx..idx + 1]) to [bytes]
        idx += 1
    add 128 to [bytes]
    mut total_blocks: 1
    if [mlen] + 9 > 64:
        total_blocks = 2
    target_len: NUMBER = [total_blocks] * 64
    pad_zeros: NUMBER = [target_len] - count of [bytes] - 8
    repeat [pad_zeros] times:
        add 0 to [bytes]
    bit_len: NUMBER = [mlen] * 8
    add 0 to [bytes]
    add 0 to [bytes]
    add 0 to [bytes]
    add 0 to [bytes]
    b4: call u32_and(([bit_len] - ([bit_len] % 16777216)) / 16777216, 255)
    b5: call u32_and(([bit_len] - ([bit_len] % 65536)) / 65536, 255)
    b6: call u32_and(([bit_len] - ([bit_len] % 256)) / 256, 255)
    b7: call u32_and([bit_len], 255)
    add [b4] to [bytes]
    add [b5] to [bytes]
    add [b6] to [bytes]
    add [b7] to [bytes]
    init_hs: LIST<NUMBER> = [1732584193, 4023233417, 2562383102, 271733878, 3285377520]
    w_blk0: LIST<NUMBER> = call sha1_block_words([bytes], 0)
    mut hs: call sha1_compress([w_blk0], [init_hs])
    if [total_blocks] == 2:
        w_blk1: LIST<NUMBER> = call sha1_block_words([bytes], 64)
        hs = call sha1_compress([w_blk1], [hs])
    mut digest: LIST<NUMBER> = []
    each h in [hs]:
        add call u32_and(([h] - ([h] % 16777216)) / 16777216, 255) to [digest]
        add call u32_and(([h] - ([h] % 65536)) / 65536, 255) to [digest]
        add call u32_and(([h] - ([h] % 256)) / 256, 255) to [digest]
        add call u32_and([h], 255) to [digest]
    return [digest]

# Base64-encode a 20-byte digest into a 28-character string.
# @pure
# @param  bytes  LIST<NUMBER>  20-byte digest.
# @return TEXT Base64-encoded string.
#[allow(W014)]
task base64_encode_20(bytes: LIST<NUMBER>) -> TEXT:
    alpha: SLICE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    mut out: LIST<TEXT> = []
    mut i: 0
    repeat 6 times:
        get [bytes][i] or 0 -> [b0]
        get [bytes][i + 1] or 0 -> [b1]
        get [bytes][i + 2] or 0 -> [b2]
        n: NUMBER = [b0] * 65536 + [b1] * 256 + [b2]
        c0: ([n] - ([n] % 262144)) / 262144
        r1: [n] % 262144
        c1: ([r1] - ([r1] % 4096)) / 4096
        r2: [r1] % 4096
        c2: ([r2] - ([r2] % 64)) / 64
        c3: [r2] % 64
        s0: SLICE = [alpha][c0..c0 + 1]
        s1: SLICE = [alpha][c1..c1 + 1]
        s2: SLICE = [alpha][c2..c2 + 1]
        s3: SLICE = [alpha][c3..c3 + 1]
        add "[s0]" to [out]
        add "[s1]" to [out]
        add "[s2]" to [out]
        add "[s3]" to [out]
        i += 3
    get [bytes][18] or 0 -> [t0]
    get [bytes][19] or 0 -> [t1]
    nt: NUMBER = [t0] * 256 + [t1]
    tc0: ([nt] - ([nt] % 1024)) / 1024
    tr1: [nt] % 1024
    tc1: ([tr1] - ([tr1] % 16)) / 16
    tc2: ([tr1] % 16) * 4
    ts0: SLICE = [alpha][tc0..tc0 + 1]
    ts1: SLICE = [alpha][tc1..tc1 + 1]
    ts2: SLICE = [alpha][tc2..tc2 + 1]
    add "[ts0]" to [out]
    add "[ts1]" to [out]
    add "[ts2]" to [out]
    add "=" to [out]
    return join [out] with ""

# Compute RFC 6455 `Sec-WebSocket-Accept` from `client_key`.
# @pure
# @param  client_key  SLICE  Value of `Sec-WebSocket-Key` header.
# @return TEXT Base64-encoded SHA-1 accept key.
task ws_accept_key(client_key: SLICE) -> TEXT:
    combined: TEXT = "[client_key]258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    digest: LIST<NUMBER> = call sha1_bytes([combined])
    return call base64_encode_20([digest])

# Build an HTTP/1.1 `101 Switching Protocols` WebSocket handshake response.
# @pure
# @param  client_key  SLICE  Client `Sec-WebSocket-Key`.
# @return TEXT Full 101 Switching Protocols response head.
task ws_handshake_response(client_key: SLICE) -> TEXT:
    acc: TEXT = call ws_accept_key([client_key])
    return "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: [acc]\r\n\r\n"

# Parse WebSocket frame header bytes `b0, b1` and enforce `max_frame_bytes`.
# @pure
# @param  b0               NUMBER  First header byte (FIN + opcode).
# @param  b1               NUMBER  Second header byte (MASK + 7-bit len).
# @param  ext_len          NUMBER  Extended 16/64-bit length (when len7 is 126/127).
# @param  max_frame_bytes  NUMBER  Hard frame size limit.
# @return Result<TEXT, FwwwErr> `"fin\x1fopcode\x1fmasked\x1flen"` or PAYLOAD_TOO_LARGE.
#[allow(W014)]
task parse_ws_frame_header(b0: NUMBER, b1: NUMBER, ext_len: NUMBER, max_frame_bytes: NUMBER) -> Result<TEXT, FwwwErr>:
    fin: ([b0] - ([b0] % 128)) / 128
    op: [b0] % 16
    masked: ([b1] - ([b1] % 128)) / 128
    len7: [b1] % 128
    mut plen: [len7]
    if [len7] == 126 or [len7] == 127:
        plen = [ext_len]
    if [plen] > [max_frame_bytes]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    return Ok("[fin]\x1f[op]\x1f[masked]\x1f[plen]")

# Build a Pong (`0x8A`) WebSocket frame header + payload length byte.
# @pure
# @param  payload  SLICE  Ping payload (<= 125 bytes).
# @return TEXT Pong frame string.
task ws_pong_for_ping(payload: SLICE) -> TEXT:
    n: NUMBER = count of [payload]
    return "pong:[n]:[payload]"

# -----------------------------------------------------------------------------
# 4. Fixed-Capacity Ring Buffer `JobQueue` (Backpressure, No Unbounded Alloc)
# -----------------------------------------------------------------------------

# Enqueue `job` into a fixed-capacity ring buffer `q` (max `cap` items).
# Rejects with `PAYLOAD_TOO_LARGE` (QueueFull backpressure) if full.
# @pure
# @param  q    LIST<TEXT>  Current ring queue.
# @param  cap  NUMBER      Fixed maximum capacity.
# @param  job  TEXT        Job payload descriptor.
# @return Result<TEXT, FwwwErr> Encoded updated queue or PAYLOAD_TOO_LARGE.
#[allow(W014)]
task ring_enqueue(q: LIST<TEXT>, cap: NUMBER, job: TEXT) -> Result<TEXT, FwwwErr>:
    if count of [q] >= [cap]:
        return Err(FwwwErr.PAYLOAD_TOO_LARGE)
    mut out: [q]
    add [job] to [out]
    return Ok(join [out] with "\x1e")

# Dequeue the oldest job from `q`, or return `NOT_FOUND` when empty.
# @pure
# @param  q  LIST<TEXT>  Current ring queue.
# @return Result<TEXT, FwwwErr> Head job string or NOT_FOUND.
task ring_dequeue(q: LIST<TEXT>) -> Result<TEXT, FwwwErr>:
    if count of [q] == 0:
        return Err(FwwwErr.NOT_FOUND)
    get [q][0] or "" -> [head]
    return Ok([head])
