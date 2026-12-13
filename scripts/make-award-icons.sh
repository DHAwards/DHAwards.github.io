#!/usr/bin/env bash
#
# make-award-icons.sh
#
# Draws the "DH Awards <year> / Winner: <category>" icons used on the results
# pages, with ImageMagick only (no SVG needed).
#
# Usage:
#   scripts/make-award-icons.sh [options] YEAR [YEAR...]
#
# Writes one PNG per category, named  DHAwards<YEAR>-<slug>.png, for example
#   assets/uploads/2026/12/DHAwards2027-viz.png
# With a different first line (--prefix 'Runner-up:') the name gets a matching
# suffix, so the winner icons are never mistaken for them or skipped:
#   assets/uploads/2026/12/DHAwards2027-viz-runner-up.png
# Every icon has the same height, border, "DH Awards" block and year box; only
# the category text (and so the width) differs. Existing files are left alone
# unless you give --force, so the script is safe to re-run.
#
# Categories live in scripts/award-icons.conf, one per line:
#     slug: First line / Second line
# (at most two lines, which appear under the "Winner:" line). To add a new
# category in a later year, either edit that file or do it in one step:
#     scripts/make-award-icons.sh --add 'ethics: DH ethics / or policy' 2027
#
# Options:
#   -o, --out DIR        Output folder (default: assets/uploads/<this year>/<this month>
#                        under the site folder; the folder is created if needed).
#       --conf FILE      Category list (default: award-icons.conf next to this script).
#       --add 'slug: A / B'  Add a category to the list first (an existing slug with
#                        different text is an error), then carry on.
#       --only a,b       Only these slugs.
#       --prefix TEXT    First text line of the category block (default: Winner:).
#                        Anything but Winner: adds a suffix to the file names, made from
#                        the text ('Runner-up:' -> -runner-up, '2nd Runner Up:' -> -2nd-runner-up).
#       --suffix NAME    Choose that file-name suffix yourself (letters, digits, - and _);
#                        needed only when the text has no ASCII letters or digits.
#   -f, --force          Overwrite icons that already exist.
#   -n, --dry-run        Show what would be written; write nothing.
#       --list           Show the categories and exit.
#   -h, --help           Show this help.
#
# Needs ImageMagick (convert or magick) and the DejaVu fonts
# (Ubuntu: sudo apt install imagemagick fonts-dejavu-core).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SITE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CONF="$SCRIPT_DIR/award-icons.conf"
OUT=""
PREFIX="Winner:"
SUFFIX_OPT=""
FORCE=0
DRY=0
LIST=0
ONLY=""
ADD=()
YEARS=()

# ---------------------------------------------------------------- design
# All measurements are in final pixels and shared by every icon.
S=8                       # drawing scale; the result is shrunk by this factor
H=65                      # icon height
BORDER=1.15               # white frame
FONT_SANS=/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf
FONT_COND=/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed.ttf
# "DH" / "Awards", right-aligned against the year box
LEFT_PT=24;  LEFT_EDGE=93.0;  DH_BASE=23.0;  AWARDS_BASE=53.8
# the white year box and the rotated year inside it
BOX_L=95.56; BOX_R=116.33; BOX_T=4.07; BOX_B=60.03
YEAR_PT=20.4; YEAR_CX=106.5; YEAR_CY=32.0
# category text: one line per row, left-aligned, to the right of the box
TEXT_PT=18;  TEXT_X=121.3;  TEXT_BASE1=19.0;  TEXT_PITCH=20.0;  RIGHT_PAD=4.5
# ----------------------------------------------------------------------------

die() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--out)     [ $# -ge 2 ] || die "$1 needs a value"; OUT="$2"; shift ;;
    --conf)       [ $# -ge 2 ] || die "$1 needs a value"; CONF="$2"; shift ;;
    --add)        [ $# -ge 2 ] || die "$1 needs a value"; ADD+=("$2"); shift ;;
    --only)       [ $# -ge 2 ] || die "$1 needs a value"; ONLY="$2"; shift ;;
    --prefix)     [ $# -ge 2 ] || die "$1 needs a value"; PREFIX="$2"; shift ;;
    --suffix)     [ $# -ge 2 ] || die "$1 needs a value"; SUFFIX_OPT="$2"; shift ;;
    -f|--force)   FORCE=1 ;;
    -n|--dry-run) DRY=1 ;;
    --list)       LIST=1 ;;
    -h|--help)    usage; exit 0 ;;
    [0-9][0-9][0-9][0-9]) YEARS+=("$1") ;;
    -*)           die "unknown option: $1 (try --help)" ;;
    *)            die "unknown argument: $1 (a year is four digits; try --help)" ;;
  esac
  shift
done

# ---------------------------------------------------------------- file-name suffix
# "Winner:" keeps the plain names (DHAwards2026-viz.png); any other first line
# gets its own, so different kinds of icon can sit side by side.
[ -n "$(trim_ws=${PREFIX//[[:space:]]/}; echo "$trim_ws")" ] || die "--prefix must not be empty"
if [ -n "$SUFFIX_OPT" ]; then
  [[ "$SUFFIX_OPT" =~ ^[A-Za-z0-9_-]+$ ]] || die "--suffix may only contain letters, digits, - and _: '$SUFFIX_OPT'"
  NAME_SUFFIX="-$SUFFIX_OPT"
else
  PSLUG="$(printf '%s' "$PREFIX" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')"
  if [ "$PSLUG" = winner ]; then
    NAME_SUFFIX=""
  elif [ -n "$PSLUG" ]; then
    NAME_SUFFIX="-$PSLUG"
  else
    die "cannot make a file-name suffix from --prefix '$PREFIX'; give one with --suffix NAME"
  fi
fi

# ---------------------------------------------------------------- tools
if command -v magick >/dev/null 2>&1; then IM=(magick); else IM=(convert); fi
command -v "${IM[0]}" >/dev/null 2>&1 || die "ImageMagick not found (sudo apt install imagemagick)"
for f in "$FONT_SANS" "$FONT_COND"; do
  [ -f "$f" ] || die "font not found: $f (sudo apt install fonts-dejavu-core)"
done

# ---------------------------------------------------------------- categories
trim() { local v="$1"; v="${v#"${v%%[![:space:]]*}"}"; v="${v%"${v##*[![:space:]]}"}"; printf '%s' "$v"; }

parse_def() {   # "slug: A / B"  ->  sets P_SLUG, P_L1, P_L2
  local def="$1" rest
  [[ "$def" == *:* ]] || die "category must look like 'slug: First line / Second line', got: $def"
  P_SLUG="$(trim "${def%%:*}")"; rest="$(trim "${def#*:}")"
  [[ "$P_SLUG" =~ ^[A-Za-z0-9_-]+$ ]] || die "slug may only contain letters, digits, - and _: '$P_SLUG'"
  P_L1="$rest"; P_L2=""
  if [[ "$rest" == *" / "* ]]; then P_L1="$(trim "${rest%% / *}")"; P_L2="$(trim "${rest#* / }")"; fi
  [[ "$P_L2" != *" / "* ]] || die "at most two lines are allowed (use one ' / '): $def"
  [ -n "$P_L1" ] || die "category '$P_SLUG' has no text"
}

if [ ! -f "$CONF" ]; then
  [ ${#ADD[@]} -gt 0 ] && [ "$DRY" = 0 ] && : > "$CONF"      # --add may start a new list
  [ -f "$CONF" ] || [ ${#ADD[@]} -gt 0 ] || die "category list not found: $CONF"
fi

for def in "${ADD[@]+"${ADD[@]}"}"; do
  parse_def "$def"
  existing="$(grep -E "^[[:space:]]*${P_SLUG}[[:space:]]*:" "$CONF" || true)"
  if [ -n "$existing" ]; then
    new_norm="$P_L1 / $P_L2"; old="${existing#*:}"; old="$(trim "$old")"; [ -n "$P_L2" ] || new_norm="$P_L1"
    [ "$old" = "$new_norm" ] || die "'$P_SLUG' is already in $CONF as '$old'; edit that file to change it"
    echo "category '$P_SLUG' is already in the list"
  elif [ "$DRY" = 1 ]; then
    echo "would add to $CONF: $P_SLUG: ${P_L1}${P_L2:+ / $P_L2}"
  else
    [ -s "$CONF" ] && [ -n "$(tail -c1 "$CONF")" ] && echo >> "$CONF"
    echo "$P_SLUG: ${P_L1}${P_L2:+ / $P_L2}" >> "$CONF"
    echo "added to $CONF: $P_SLUG: ${P_L1}${P_L2:+ / $P_L2}"
  fi
done

SLUGS=(); L1S=(); L2S=()
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%%#*}"; [ -n "$(trim "$line")" ] || continue
  parse_def "$line"
  for s in "${SLUGS[@]+"${SLUGS[@]}"}"; do [ "$s" != "$P_SLUG" ] || die "slug '$P_SLUG' appears twice in $CONF"; done
  SLUGS+=("$P_SLUG"); L1S+=("$P_L1"); L2S+=("$P_L2")
done < "$CONF"
if [ "$DRY" = 1 ] && [ ${#ADD[@]} -gt 0 ]; then   # show dry-run additions as part of the list
  for def in "${ADD[@]}"; do
    parse_def "$def"; found=0
    for s in "${SLUGS[@]+"${SLUGS[@]}"}"; do [ "$s" != "$P_SLUG" ] || found=1; done
    [ "$found" = 1 ] || { SLUGS+=("$P_SLUG"); L1S+=("$P_L1"); L2S+=("$P_L2"); }
  done
fi
[ ${#SLUGS[@]} -gt 0 ] || die "no categories in $CONF"

if [ "$LIST" = 1 ]; then
  for i in "${!SLUGS[@]}"; do printf '%-18s %s%s\n' "${SLUGS[$i]}" "${L1S[$i]}" "${L2S[$i]:+ / ${L2S[$i]}}"; done
  exit 0
fi

if [ -n "$ONLY" ]; then
  IFS=, read -r -a want <<< "$ONLY"
  for w in "${want[@]}"; do
    ok=0; for s in "${SLUGS[@]}"; do [ "$s" != "$w" ] || ok=1; done
    [ "$ok" = 1 ] || die "--only: no category '$w' (see --list)"
  done
fi
selected() { [ -z "$ONLY" ] && return 0; local w; for w in "${want[@]}"; do [ "$w" != "$1" ] || return 0; done; return 1; }

if [ ${#YEARS[@]} -eq 0 ]; then
  [ ${#ADD[@]} -gt 0 ] && exit 0
  die "give at least one year, e.g.  scripts/make-award-icons.sh 2027"
fi

[ -n "$OUT" ] || OUT="$SITE_DIR/assets/uploads/$(date +%Y)/$(date +%m)"

# ---------------------------------------------------------------- drawing
px() { awk -v v="$1" -v s="$S" 'BEGIN{printf "%d", v*s + 0.5}'; }          # pixels -> scaled pixels
text_w() { "${IM[@]}" -font "$1" -pointsize "$2" "label:$3" -format %w info:; }  # width at that size

TMP="$(mktemp -d "${TMPDIR:-/tmp}/award-icons.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

make_icon() {   # year slug line1 line2 outfile
  local year="$1" l1="$3" l2="$4" file="$5"
  local lines=("$PREFIX" "$l1"); [ -z "$l2" ] || lines+=("$l2")
  [ ${#lines[@]} -le 3 ] || die "too many text lines for $2"

  # width: left block is fixed, the right part follows the widest category line
  local widest=0 w t
  for t in "${lines[@]}"; do
    w="$(text_w "$FONT_COND" "$(px $TEXT_PT)" "$t")"; [ "$w" -le "$widest" ] || widest="$w"
  done
  local W; W="$(awk -v x="$TEXT_X" -v w="$widest" -v s="$S" -v p="$RIGHT_PAD" 'BEGIN{printf "%d", x + w/s + p + 0.5}')"

  # right-aligned "DH" and "Awards"
  local dh_x aw_x
  dh_x=$(( $(px $LEFT_EDGE) - $(text_w "$FONT_SANS" "$(px $LEFT_PT)" "DH") ))
  aw_x=$(( $(px $LEFT_EDGE) - $(text_w "$FONT_SANS" "$(px $LEFT_PT)" "Awards") ))

  # the year, turned to read upwards, trimmed so it can be centred by its ink
  "${IM[@]}" -background white -fill black -font "$FONT_SANS" -pointsize "$(px $YEAR_PT)" \
      "label:$year" -rotate -90 -trim +repage "$TMP/year.png"
  local yw yh yx yy
  yw="$("${IM[@]}" "$TMP/year.png" -format %w info:)"
  yh="$("${IM[@]}" "$TMP/year.png" -format %h info:)"
  yx=$(( $(px $YEAR_CX) - yw / 2 )); yy=$(( $(px $YEAR_CY) - yh / 2 ))
  # the year must fit inside the box with a little room
  [ $(( yh )) -le $(( $(px $BOX_B) - $(px $BOX_T) - 4 * S )) ] || die "year '$year' is too long for the box"

  local cmd=("${IM[@]}" -size "$(( W * S ))x$(( H * S ))" xc:white
    -fill black -draw "rectangle $(px $BORDER),$(px $BORDER) $(( W * S - $(px $BORDER) - 1 )),$(( H * S - $(px $BORDER) - 1 ))"
    -fill white -draw "rectangle $(px $BOX_L),$(px $BOX_T) $(( $(px $BOX_R) - 1 )),$(( $(px $BOX_B) - 1 ))"
    -font "$FONT_SANS" -pointsize "$(px $LEFT_PT)"
    -annotate "+${dh_x}+$(px $DH_BASE)" "DH"
    -annotate "+${aw_x}+$(px $AWARDS_BASE)" "Awards"
    "$TMP/year.png" -geometry "+${yx}+${yy}" -composite
    -font "$FONT_COND" -pointsize "$(px $TEXT_PT)" -fill white)
  local i y
  for i in "${!lines[@]}"; do
    y="$(awk -v b="$TEXT_BASE1" -v p="$TEXT_PITCH" -v i="$i" 'BEGIN{print b + p*i}')"
    cmd+=(-annotate "+$(px $TEXT_X)+$(px $y)" "${lines[$i]}")
  done
  cmd+=(-filter Box -resize "${W}x${H}!" -colorspace Gray -type Grayscale -depth 8
        -strip -define png:color-type=0 "$file")
  "${cmd[@]}"
}

[ "$DRY" = 1 ] || mkdir -p "$OUT"
made=0; kept=0
for year in "${YEARS[@]}"; do
  for i in "${!SLUGS[@]}"; do
    selected "${SLUGS[$i]}" || continue
    f="$OUT/DHAwards${year}-${SLUGS[$i]}${NAME_SUFFIX}.png"
    if [ -e "$f" ] && [ "$FORCE" = 0 ]; then echo "exists, left alone: $f"; kept=$((kept+1)); continue; fi
    if [ "$DRY" = 1 ]; then echo "would write: $f   (${L1S[$i]}${L2S[$i]:+ / ${L2S[$i]}})"; continue; fi
    make_icon "$year" "${SLUGS[$i]}" "${L1S[$i]}" "${L2S[$i]}" "$f"
    echo "wrote: $f ($("${IM[@]}" "$f" -format '%wx%h' info:))"; made=$((made+1))
  done
done
[ "$DRY" = 1 ] || echo "Done: $made written, $kept already existed."
