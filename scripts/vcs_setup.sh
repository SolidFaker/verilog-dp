#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# vcs_setup.sh
#   Prepare the VCS/UVM toolchain:
#     1. Patch the smart quotes in the VCS-bundled UVM 1.2 DPI source.
#        (Some VCS releases ship a #error line with Unicode quotes; modern GCC
#         rejects the inactive preprocessor line.)
#     2. Reports the pthread_yield shim path used by the Makefile.
#
#   The patch is idempotent and keeps a .bak copy.
# -----------------------------------------------------------------------------
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

VCS_BIN="$(command -v vcs || true)"
if [[ -z "$VCS_BIN" ]]; then
    echo "ERROR: vcs not found in PATH (source your tool environment or set VCS_HOME)" >&2
    exit 1
fi
if [[ -z "${VCS_HOME:-}" ]]; then
    VCS_HOME="$(cd "$(dirname "$(readlink -f "$VCS_BIN")")/.." && pwd)"
fi
export VCS_HOME
UVM_C="$VCS_HOME/etc/uvm-1.2/dpi/uvm_hdl_vcs.c"

if [[ ! -f "$UVM_C" ]]; then
    echo "ERROR: UVM 1.2 DPI source not found: $UVM_C" >&2
    exit 1
fi

if grep -q $'“\|”\|’' "$UVM_C" 2>/dev/null; then
    cp -n "$UVM_C" "$UVM_C.bak"
    python3 - "$UVM_C" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding="utf-8").read()
s2 = s.replace("“", '"').replace("”", '"').replace("’", "'")
io.open(p, "w", encoding="utf-8").write(s2)
PY
    echo "patched UVM 1.2 DPI source: $UVM_C"
else
    echo "UVM 1.2 DPI source already patched: $UVM_C"
fi

echo "VCS      : $(command -v vcs)"
echo "UVM 1.2  : $VCS_HOME/etc/uvm-1.2"
echo "pthread shim: $ROOT/scripts/vcs_pthread_yield_shim.c"
