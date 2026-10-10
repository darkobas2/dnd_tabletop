#!/usr/bin/env bash
# Runs every tests/**/test_*.gd headless with a per-script summary; exit 0 when all passed, 1 otherwise, 2 on setup errors.
# Usage: tests/run_tests.sh [name-filter]   (GODOT=<binary>, TEST_TIMEOUT=<seconds per script, default 300>)
# A script fails on a non-zero exit, a FAIL line, no PASS line, a timeout or a script error.
set -u

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT_BIN="${GODOT:-godot}"
TIMEOUT="${TEST_TIMEOUT:-300}"
FILTER="${1:-}"

if ! command -v "$GODOT_BIN" >/dev/null 2>&1; then
	echo "run_tests.sh: '$GODOT_BIN' not found (set GODOT=...)" >&2
	exit 2
fi
cd "$DIR" || exit 2

# Tests only write their sandbox; ConfigManager refuses writes into the real asset tree while this is set.
export DND_ASSETS_READONLY=1
# Tests never reach Google: no API key, and the Gemini and Veo APIs on a closed local port (the mocks set their own).
unset GEMINI_API_KEY
export GEMINI_BASE_URL="http://127.0.0.1:9/v1beta" VEO_BASE_URL="http://127.0.0.1:9/v1beta"
# V1's code next to the project: tests run its config code (read-only) on sandbox files; without it they print SKIP.
if [[ -z "${DND_V1_ROOT:-}" && -f "$DIR/../main.py" ]]; then
	DND_V1_ROOT="$(cd "$DIR/.." && pwd)"
	export DND_V1_ROOT
fi

# Refresh the global class cache so new class_name scripts resolve.
timeout 300 "$GODOT_BIN" --headless --path "$DIR" --import >/dev/null 2>&1

mapfile -t TESTS < <(find tests -type f -name 'test_*.gd' 2>/dev/null | sort -u)
if [[ ${#TESTS[@]} -eq 0 ]]; then
	echo "run_tests.sh: no tests found" >&2
	exit 2
fi

pass=0
fail=0
checks=0
skipped=0
failed=()
for t in "${TESTS[@]}"; do
	if [[ -n "$FILTER" && "$t" != *"$FILTER"* ]]; then
		continue
	fi
	start=$(date +%s%N)
	out=$(timeout "$TIMEOUT" "$GODOT_BIN" --headless --path "$DIR" -s "res://$t" 2>&1)
	rc=$?
	ms=$(( ($(date +%s%N) - start) / 1000000 ))
	npass=$(grep -c '^PASS' <<<"$out")
	nfail=$(grep -c '^FAIL' <<<"$out")
	nskip=$(grep -c '^SKIP' <<<"$out")
	checks=$((checks + npass + nfail))
	skipped=$((skipped + nskip))
	reason=""
	if [[ $rc -eq 124 ]]; then
		reason="timeout after ${TIMEOUT}s"
	elif [[ $rc -ne 0 ]]; then
		reason="exit code $rc"
	fi
	if [[ $nfail -gt 0 ]]; then
		reason="${reason:+$reason, }$nfail failed check(s)"
	fi
	if [[ $npass -eq 0 && $nfail -eq 0 ]]; then
		reason="${reason:+$reason, }no checks ran"
	fi
	if grep -qE 'SCRIPT ERROR|Parse Error|Compile Error' <<<"$out"; then
		reason="${reason:+$reason, }script error"
	fi
	if [[ -z "$reason" ]]; then
		pass=$((pass + 1))
		printf 'PASS  %-34s %4d checks  %6d ms%s\n' "$t" "$npass" "$ms" "$( [[ $nskip -gt 0 ]] && echo "  ($nskip skipped)")"
		grep '^SKIP' <<<"$out" | sed 's/^/        /'
	else
		fail=$((fail + 1))
		failed+=("$t")
		printf 'FAIL  %-34s %4d/%d checks  %6d ms  (%s)\n' "$t" "$npass" "$((npass + nfail))" "$ms" "$reason"
		grep -E '^FAIL|SCRIPT ERROR|Parse Error|Compile Error' <<<"$out" | head -20 | sed 's/^/        /'
		if [[ $nfail -eq 0 ]]; then
			tail -15 <<<"$out" | sed 's/^/        | /'
		fi
	fi
done

echo "----------------------------------------------------------------------"
echo "test scripts: $pass passed, $fail failed   (checks: $checks$( [[ $skipped -gt 0 ]] && echo ", skipped: $skipped"))"
if [[ $fail -gt 0 ]]; then
	printf 'failed: %s\n' "${failed[@]}"
	exit 1
fi
exit 0
