#!/bin/ash
# Imperial March via HDD seeks — read-only, ash + dd (+ awk).
# Kimax BS-U35WF USB disk: /dev/sda. Single pass only (never loops).
#
# Usage: imperial_march_hdd.sh [/dev/sda] [--bpm 110] [--rate 12]

DEVICE=/dev/sda
BPM=110
RATE=8
SECTOR=4096
# Cap head travel so USB bridges (Kimax ASMT) don't lock the bus.
# Override: --max-span BYTES (default 32GiB).
MAX_SPAN=$((32 * 1024 * 1024 * 1024))

while [ $# -gt 0 ]; do
	case $1 in
	--bpm) BPM=$2; shift 2 ;;
	--rate) RATE=$2; shift 2 ;;
	--max-span) MAX_SPAN=$2; shift 2 ;;
	--help|-h)
		echo "Usage: $0 [/dev/sdX] [--bpm N] [--rate N] [--max-span BYTES]"
		echo "  Single pass through the song; then exits."
		exit 0
		;;
	/*) DEVICE=$1; shift ;;
	*) echo "Unknown arg: $1" >&2; exit 1 ;;
	esac
done

# Longer Imperial March fragment (MIDI note:beats). x = rest.
SONG="
55:1.5 55:1.5 55:1.5 51:0.9 58:0.6 55:1.5 51:0.9 58:0.6 55:3
62:1.5 62:1.5 62:1.5 63:0.9 58:0.6 54:1.5 51:0.9 58:0.6 55:3
x:0.5
67:1.5 55:1.0 55:0.5 67:1.5 66:0.9 65:0.3 64:0.3 63:0.3 64:0.6
x:0.6 56:0.6 61:1.5 60:0.9 59:0.3 58:0.3 57:0.3 58:0.6
x:0.6 51:0.6 58:1.5 51:0.9 58:0.6 55:3
x:0.5
67:1.5 55:1.0 55:0.5 67:1.5 66:0.9 65:0.3 64:0.3 63:0.3 64:0.6
x:0.6 56:0.6 61:1.5 60:0.9 59:0.3 58:0.3 57:0.3 58:0.6
x:0.6 51:0.6 58:1.5 51:0.9 58:0.6 55:3
x:1
"

sys=/sys/block/${DEVICE##*/}/size
[ -b "$DEVICE" ] || {
	echo "Not a block device: $DEVICE" >&2
	exit 1
}
[ -r "$sys" ] || {
	echo "Missing $sys" >&2
	exit 1
}

# Full disk size (512-byte sysfs sectors). skip= for 4K blocks fits signed 32-bit on 4TB.
DISK_SIZE=$(awk '{ printf "%.0f", $1 * 512 }' "$sys")
DISK_GB=$(awk -v s="$DISK_SIZE" 'BEGIN { printf "%.1f", s / 1e9 }')
too_small=$(awk -v s="$DISK_SIZE" 'BEGIN { print (s < 100*1024*1024) ? 1 : 0 }')
[ "$too_small" = 0 ] || {
	echo "Disk too small" >&2
	exit 1
}

# ash [ ] is 32-bit; compare sizes in awk
WINDOW=$(awk -v disk="$DISK_SIZE" -v max="$MAX_SPAN" 'BEGIN {
	if (max + 0 > 0 && disk + 0 > max + 0) print max
	else print disk
}')
WIN_GB=$(awk -v s="$WINDOW" 'BEGIN { printf "%.1f", s / 1e9 }')

rot=$(cat /sys/block/${DEVICE##*/}/queue/rotational 2>/dev/null || echo "?")
echo "Playing Imperial March on $DEVICE (${DISK_GB} GB disk, ${WIN_GB} GB seek window, rotational=$rot)"
echo "Read-only dd seeks, one pass. Ctrl+C to stop early."

note_span() {
	# Spans within MAX_SPAN window → audible travel without USB bus lockup
	awk -v note="$1" -v win="$WINDOW" -v sec="$SECTOR" 'BEGIN {
		ratio = 0.5 * (2 ^ (-(note - 55) / 24))
		if (ratio < 0.05) ratio = 0.05
		if (ratio > 0.85) ratio = 0.85
		span = int(win * ratio / sec) * sec
		if (span < sec) span = sec
		printf "%.0f", span
	}'
}

rand_base() {
	awk -v win="$WINDOW" -v span="$1" -v sec="$SECTOR" 'BEGIN {
		srand()
		max = int((win - span - sec) / sec)
		if (max < 1) max = 1
		printf "%.0f", int(rand() * max) * sec
	}'
}

position=0
trap 'echo; echo "Imperial March stopped."; exit 0' INT TERM

for pair in $SONG; do
	note=${pair%%:*}
	dur=${pair#*:}

	if [ "$note" = x ]; then
		rest=$(awk -v d="$dur" -v bpm="$BPM" 'BEGIN {
			s = int(d * 60 / bpm + 0.5)
			if (s < 1) s = 1
			print s
		}')
		sleep "$rest"
		continue
	fi

	nseek=$(awk -v d="$dur" -v bpm="$BPM" -v r="$RATE" 'BEGIN {
		n = int(d * 60 / bpm * r + 0.5)
		if (n < 1) n = 1
		print n
	}')
	span=$(note_span "$note")
	base=$(rand_base "$span")
	echo "Note $note (${dur} beats, $nseek seeks)"

	i=0
	while [ "$i" -lt "$nseek" ]; do
		skip=$(awk -v base="$base" -v span="$span" -v pos="$position" -v sec="$SECTOR" 'BEGIN {
			srand()
			o = (pos % 2 == 0) ? base : base + span
			o += int(rand() * 8) * sec
			printf "%.0f", o / sec
		}')
		dd if="$DEVICE" bs="$SECTOR" skip="$skip" count=1 of=/dev/null 2>/dev/null || break
		position=$((position + 1))
		i=$((i + 1))
	done
done

echo "Done."
