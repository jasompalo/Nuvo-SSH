#!/bin/sh
# Control the NuVo P200 front-panel RGB LED via /sys/class/leds/nuvo:{red,green,blue}.
# Usage:
#   nuvo_led.sh <color>
#   nuvo_led.sh <r> <g> <b>
#   nuvo_led.sh <#rrggbb>
#   nuvo_led.sh solid|blink|breathe|heartbeat|timer-advanced <color>
#   nuvo_led.sh rainbow [delay_microseconds]
#   nuvo_led.sh rainbow-stop
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
CONNECT="$HERE/connect_nuvo.sh"

stop_rainbow_remote='if [ -f /tmp/nuvo_rainbow.pid ]; then kill $(cat /tmp/nuvo_rainbow.pid) 2>/dev/null || true; rm -f /tmp/nuvo_rainbow.pid; fi'

if [ "$1" = "rainbow" ]; then
  DELAY_US="${2:-50000}"
  case "$DELAY_US" in
    ''|*[!0-9]*) echo "delay must be integer microseconds (e.g. 50000)" >&2; exit 1 ;;
  esac
  TMP=$(mktemp /tmp/nuvo_rainbow.XXXXXX)
  trap 'rm -f "$TMP"' EXIT
  COLORS=$(python3 - <<'PY'
import colorsys
out=[]
for i in range(120):
    h=(i*3)/360.0
    r,g,b=colorsys.hsv_to_rgb(h,1.0,1.0)
    out.append(f"{round(r*255)},{round(g*255)},{round(b*255)}")
print(" ".join(out))
PY
)
  {
    echo '#!/bin/sh'
    echo "COLORS=\"$COLORS\""
    echo "trap 'exit 0' TERM INT"
    echo 'for c in red green blue; do echo none > /sys/class/leds/nuvo:$c/trigger 2>/dev/null; done'
    echo 'while true; do'
    echo '  for c in $COLORS; do'
    echo '    r=${c%%,*}; t=${c#*,}; g=${t%%,*}; b=${t#*,}'
    echo '    echo $r > /sys/class/leds/nuvo:red/brightness'
    echo '    echo $g > /sys/class/leds/nuvo:green/brightness'
    echo '    echo $b > /sys/class/leds/nuvo:blue/brightness'
    echo "    usleep $DELAY_US"
    echo '  done'
    echo 'done'
  } > "$TMP"

  "$CONNECT" "cat > /tmp/nuvo_rainbow.sh
chmod +x /tmp/nuvo_rainbow.sh
$stop_rainbow_remote
nohup sh /tmp/nuvo_rainbow.sh </dev/null >/dev/null 2>&1 &
echo \$! > /tmp/nuvo_rainbow.pid
echo \"rainbow started pid \$(cat /tmp/nuvo_rainbow.pid), delay ${DELAY_US}us\"" < "$TMP" 2>&1 | tail -3
  exit 0
fi

if [ "$1" = "rainbow-stop" ]; then
  "$CONNECT" "$stop_rainbow_remote; echo 'rainbow stopped'" 2>&1 | tail -2
  exit 0
fi

MODE="solid"
case "$1" in
  solid|blink|breathe|heartbeat|timer-advanced) MODE="$1"; shift ;;
esac

if [ "$#" -eq 0 ]; then
  echo "Usage: $0 [solid|blink|breathe|heartbeat|timer-advanced] <color|r g b|#rrggbb>" >&2
  exit 1
fi

RGB=$(python3 - "$@" <<'PY'
import sys
names = {
    'red': (255,0,0), 'green': (0,255,0), 'blue': (0,0,255),
    'white': (255,255,255), 'yellow': (255,255,0), 'cyan': (0,255,255),
    'magenta': (255,0,255), 'purple': (128,0,255), 'orange': (255,128,0),
    'pink': (255,105,180), 'warm': (255,180,90), 'off': (0,0,0),
}
argv = sys.argv[1:]
if len(argv) == 1:
    s = argv[0]
    if s.startswith('#'):
        if len(s) != 7:
            sys.exit('hex color must be #rrggbb')
        r, g, b = int(s[1:3],16), int(s[3:5],16), int(s[5:7],16)
    else:
        key = s.lower().replace('-', '').replace('_', '')
        if key not in names:
            sys.exit(f'unknown color: {s}')
        r, g, b = names[key]
elif len(argv) == 3:
    r, g, b = [int(x) for x in argv]
else:
    sys.exit('give one color name/hex or three numbers r g b')
for v in (r,g,b):
    if not 0 <= v <= 255:
        sys.exit('RGB values must be 0-255')
print(r, g, b)
PY
)
set -- $RGB
R=$1; G=$2; B=$3
TRIGGER="$MODE"
[ "$MODE" = blink ] && TRIGGER=timer

"$CONNECT" "
$stop_rainbow_remote
set -e
for c in red green blue; do echo none > /sys/class/leds/nuvo:\$c/trigger; done
echo $R > /sys/class/leds/nuvo:red/brightness
echo $G > /sys/class/leds/nuvo:green/brightness
echo $B > /sys/class/leds/nuvo:blue/brightness
if [ '$MODE' != solid ]; then
  [ $R -gt 0 ] && echo $TRIGGER > /sys/class/leds/nuvo:red/trigger
  [ $G -gt 0 ] && echo $TRIGGER > /sys/class/leds/nuvo:green/trigger
  [ $B -gt 0 ] && echo $TRIGGER > /sys/class/leds/nuvo:blue/trigger
fi
echo 'LED set: R=$R G=$G B=$B mode=$MODE (red='\"\$(cat /sys/class/leds/nuvo:red/brightness)\"' green='\"\$(cat /sys/class/leds/nuvo:green/brightness)\"' blue='\"\$(cat /sys/class/leds/nuvo:blue/brightness)\"')'
" 2>&1 | tail -3
