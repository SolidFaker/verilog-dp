#!/usr/bin/env bash
# Run the UVM test list for the TX/RX + AUX loopback top.
# Tests are selected by +UVM_TESTNAME; randomization is inside UVM.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${BUILD:-build}"
DIR="$ROOT/$BUILD/uvm_top"
LIST="$ROOT/tb/uvm/top/tests.list"
COV="${COV:-0}"
SEED="${SEED:-}"

if [[ ! -x "$DIR/simv" ]]; then
    echo "ERROR: $DIR/simv not found; run 'make uvm_build' first" >&2
    exit 1
fi

while read -r test_name; do
    [[ -z "$test_name" || "$test_name" == \#* ]] && continue
    args=(+UVM_TESTNAME="$test_name")
    [[ -n "$SEED" ]] && args+=(+ntb_random_seed="$SEED")
    if [[ "$COV" == "1" ]]; then
        args+=(-cm line+cond+fsm+tgl+branch -cm_dir "$DIR/cov.vdb" -cm_name "$test_name")
    fi
    echo "=== UVM: $test_name ==="
    (cd "$DIR" && ./simv "${args[@]}" -l "sim_${test_name}.log")
done < "$LIST"
