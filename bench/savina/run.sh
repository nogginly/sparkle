#!/usr/bin/env bash
# Times each Savina benchmark at the paper's full size: best of five runs on
# one scheduler thread, and best of five on the default thread count. It
# reports CPU time (user plus system), and wall time beside it: on some
# virtual machines wall time is coarse, and a Pony program's start and stop
# alone can take tens of milliseconds.
# Usage: bench/savina/run.sh [benchmark ...]
#
# THREADS lists the scheduler thread counts to time, "all" meaning the
# runtime's default (one per core); it defaults to "1 all". FLAGS adds
# runtime options to every run, such as --ponynoblock. For example:
#   THREADS="1 2 4 6 18" FLAGS=--ponynoblock bench/savina/run.sh ping_pong
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"

# Savina's sizes, scaled up so that each run takes about a second of CPU on
# one thread: at the paper's own sizes the start and stop of the runtime
# outweigh the work.
sizes() {
  case $1 in
    ping_pong) echo "4000000" ;;
    counting) echo "20000000" ;;
    thread_ring) echo "100 10000000" ;;
    fork_join_throughput) echo "60 300000" ;;
    fork_join_creation) echo "400000" ;;
    chameneos) echo "2000000" ;;
    big) echo "120 20000" ;;
    bank_transaction) echo "1000 500000" ;;
    dining_philosophers) echo "20 300000" ;;
    sleeping_barber) echo "80000 1000 5000 1000" ;;
    cigarette_smokers) echo "600000 1000" ;;
    bounded_buffer) echo "50 40 40 80000 25" ;;
    concurrent_dictionary) echo "20 100000 1000 10" ;;
    sorted_list) echo "20 40000 1000 10 1" ;;
    logistic_map) echo "10 600000" ;;
    precise_pi) echo "1300 4" ;;
    trapezoid) echo "10 40000000" ;;
    sieve) echo "300000 1000" ;;
    quicksort) echo "1000000 100" ;;
    radix_sort) echo "1000000 20" ;;
    matrix_multiplication) echo "512 1024" ;;
    nqueens) echo "13 3" ;;
    apsp) echo "384 32" ;;
    sor) echo "200 4 700" ;;
    astar) echo "2000 8" ;;
    filter_bank) echo "200000 8 32" ;;
    uct) echo "17 4 100" ;;
    facility_location) echo "3000000" ;;
    *) return 1 ;;
  esac
}
order=(ping_pong counting thread_ring fork_join_throughput fork_join_creation chameneos big bank_transaction dining_philosophers sleeping_barber cigarette_smokers bounded_buffer concurrent_dictionary sorted_list logistic_map precise_pi trapezoid sieve quicksort radix_sort matrix_multiplication nqueens apsp sor astar filter_bank uct facility_location)
# Benchmarks also timed with every contract checked.
contracts_too=(bank_transaction)
ponyc=${SPARKLE_PONYC:-$root/.tools/ponyc/bin/ponyc}
runs=5
threads=${THREADS:-1 all}
read -r -a flags <<<"${FLAGS:-}"

# best_time BINARY ARGS...: "cpu wall" for the run with the least CPU time
# (user plus system, in seconds) over $runs runs.
best_time() {
  local best="" best_wall="" t cpu wall i
  local TIMEFORMAT="%U %S %R"
  for ((i = 0; i < runs; i++)); do
    t=$({ time "$@" >/dev/null; } 2>&1)
    read -r user sys wall <<<"$t"
    cpu=$(awk -v u="$user" -v s="$sys" 'BEGIN { printf "%.3f", u + s }')
    if [[ -z $best ]] || awk -v a="$cpu" -v b="$best" 'BEGIN { exit !(a < b) }'; then
      best=$cpu
      best_wall=$wall
    fi
  done
  echo "$best $best_wall"
}

report() {
  # report LABEL BINARY SIZE...
  local label=$1 binary=$2
  shift 2
  local line="" count cpu wall
  for count in $threads; do
    local option=()
    [[ $count == all ]] || option=("--ponymaxthreads=$count")
    read -r cpu wall <<<"$(best_time "$binary" "$@" ${flags[@]+"${flags[@]}"} ${option[@]+"${option[@]}"})"
    line+=$(printf '  %s: %s s cpu (%s s wall)' "$count" "$cpu" "$wall")
  done
  printf '%-22s%s\n' "$label" "$line"
}

names=("$@")
if ((${#names[@]} == 0)); then
  names=("${order[@]}")
fi

for name in "${names[@]}"; do
  if ! size=$(sizes "$name"); then
    echo "unknown benchmark: $name" >&2
    exit 1
  fi
  read -r -a args <<<"$size"
  dir=bench/savina/$name

  if [[ " ${contracts_too[*]} " == *" $name "* ]]; then
    bin/sparkle build "$dir" --release --contracts=all >/dev/null
    report "$name (contracts)" ".sparkle/bin/$name" "${args[@]}"
  fi

  bin/sparkle build "$dir" --release >/dev/null
  report "$name" ".sparkle/bin/$name" "${args[@]}"

  if [[ -f $dir/pony/main.pony ]]; then
    mkdir -p ".sparkle/pony"
    log=$("$ponyc" -b "${name}_pony" -o ".sparkle/pony" "$dir/pony" 2>&1) || {
      echo "$log" >&2
      exit 1
    }
    report "$name (pony)" ".sparkle/pony/${name}_pony" "${args[@]}"
  fi
done
