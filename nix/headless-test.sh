# Loads the mod (plus any test mods under tests/) on headless Factorio, creates a map, runs it for a
# number of ticks, and fails on load errors, script errors or a "CM-TEST FAIL" line from a test mod.
usage() {
	echo "usage: cm-headless [--no-space-age] [--ticks N] [--log-dir DIR] [ROOT]" >&2
	exit 2
}

space_age=true
ticks=1200
log_dir=""
root="$PWD"
while [ $# -gt 0 ]; do
	case "$1" in
	--no-space-age) space_age=false ;;
	--ticks)
		ticks="$2"
		shift
		;;
	--log-dir)
		log_dir="$2"
		shift
		;;
	-h | --help) usage ;;
	-*) usage ;;
	*) root="$1" ;;
	esac
	shift
done

if [ ! -f "$root/mod/info.json" ]; then
	echo "cm-headless: no mod/info.json under $root" >&2
	exit 2
fi

work="$(mktemp -d)"
mods="$work/mods"
mkdir -p "$mods"

link_mod() {
	local name
	name="$(jq -r .name "$1/info.json")"
	ln -s "$(realpath "$1")" "$mods/$name"
	echo "$name"
}

enabled=("$(link_mod "$root/mod")")
has_tests=false
if [ -d "$root/tests" ]; then
	for dir in "$root"/tests/*/; do
		[ -f "$dir/info.json" ] || continue
		enabled+=("$(link_mod "$dir")")
		has_tests=true
	done
fi

{
	echo '{"mods": [{"name": "base", "enabled": true}'
	for name in space-age quality elevated-rails recycler; do
		echo ", {\"name\": \"$name\", \"enabled\": $space_age}"
	done
	for name in "${enabled[@]}"; do
		echo ", {\"name\": \"$name\", \"enabled\": true}"
	done
	echo ']}'
} >"$mods/mod-list.json"

printf '[path]\nread-data=%s\nwrite-data=%s\n' "$FACTORIO_DATA" "$work" >"$work/config.ini"

run_factorio() {
	factorio --config "$work/config.ini" --mod-directory "$mods" "$@"
}

status=0
run_factorio --check-unused-prototype-data --create "$work/test.zip" || status=$?
if [ "$status" -eq 0 ]; then
	run_factorio --benchmark "$work/test.zip" --benchmark-ticks "$ticks" || status=$?
fi

log="$work/combined.log"
cat "$work/factorio-previous.log" "$work/factorio-current.log" >"$log" 2>/dev/null || true

echo "---- results (space-age: $space_age) ----"
grep -E "CM-TEST|Error|Performed|avg:" "$log" || true
if grep -q "CM-TEST FAIL" "$log"; then
	status=1
fi
if [ "$has_tests" = true ] && ! grep -q "CM-TEST DONE" "$log"; then
	echo "cm-headless: test mods never reported CM-TEST DONE" >&2
	status=1
fi

if [ -n "$log_dir" ]; then
	mkdir -p "$log_dir"
	cp "$log" "$log_dir/factorio.log"
fi
echo "Log: $log"
exit "$status"
