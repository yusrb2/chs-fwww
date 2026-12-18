// Lightweight progressive enhancement: confirm destructive delete actions.
document.addEventListener("DOMContentLoaded", function () {
    const deleteButtons = document.querySelectorAll("[data-confirm-delete]");
    for (const btn of deleteButtons) {
        btn.addEventListener("click", function (event) {
            if (!window.confirm("Yakin ingin menghapus pengguna ini?")) {
                event.preventDefault();
            }
        });
    }
});
