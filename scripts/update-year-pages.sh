#!/usr/bin/env bash
#
# update-year-pages.sh
#
# Rebuilds, from _data/menu.yml:
#   * the "Explore DH Awards YYYY" list on each year's landing page
#     (dhawardsYYYY/index.md), and
#   * the "All years" list on archive.md (one line per year, newest first),
# so a page or year you add to the menu also appears there. The menu is the
# single source of truth: titles, order and nesting are copied from it.
#
# Usage:
#   ./update-year-pages.sh [options] /path/to/DHAwards.github.io
#
# Options:
#   -n, --dry-run     Show what would change (as a diff); write nothing.
#   -y, --year YEAR   Only update this year's page (may be repeated). Default: all
#                     years plus the archive page.
#       --no-archive  Leave archive.md alone.
#   -h, --help        Show this help.
#
# How it works:
#   * For each year it finds the menu entry whose url is /dhawardsYYYY/
#     (the top-level one if the year appears both there and under Archive).
#   * The list under "## Explore DH Awards YYYY" is replaced. Only that heading
#     and the bullet list directly beneath it are touched; the rest of the page
#     is left alone. If the heading is missing, it is added at the end.
#   * Menu children that are languages (French, Chinese – Simplified, ...)
#     are shown inline as "(translations: ...)"; any other children become
#     nested bullets.
#   * On the archive, each year's line lists that year's top-level menu pages,
#     using short names (Nominations, Committee, FAQs). The sentence "covering
#     every year from X to Y" is kept in step. Translations are not listed there.
#   * Menu entries whose url has no matching page are reported.
#
# Requirements: bash and python3 (3.8+, standard library only).
# Keep this script outside the repository so Jekyll does not publish it.
# Safe to run repeatedly: when nothing in the menu changed, nothing is rewritten.

set -euo pipefail

DRY_RUN=0
ARCHIVE=1
YEARS=()
REPO=""

die() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    -n|--dry-run) DRY_RUN=1 ;;
    -y|--year)    [ $# -ge 2 ] || die "--year needs a value"; YEARS+=("$2"); shift ;;
    --no-archive) ARCHIVE=0 ;;
    -h|--help)    usage; exit 0 ;;
    -*)           die "unknown option: $1 (try --help)" ;;
    *)            [ -z "$REPO" ] || die "only one repository path may be given"; REPO="$1" ;;
  esac
  shift
done

[ -n "$REPO" ]                || { usage; exit 1; }
[ -d "$REPO" ]                || die "not a directory: $REPO"
REPO="$(cd "$REPO" && pwd)"
[ -f "$REPO/_data/menu.yml" ] || die "$REPO has no _data/menu.yml (is this the site repository?)"
command -v python3 >/dev/null || die "python3 is required"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || die "python3 3.8 or newer is required"
for y in ${YEARS[@]+"${YEARS[@]}"}; do
  case "$y" in [0-9][0-9][0-9][0-9]) ;; *) die "--year must be a four-digit year, got: $y" ;; esac
done

PYFILE="$(mktemp "${TMPDIR:-/tmp}/dhawards-years.XXXXXX")"
trap 'rm -f "$PYFILE"' EXIT

cat > "$PYFILE" <<'PYEOF'
import difflib, os, re, sys

ROOT, DRY = os.path.abspath(sys.argv[1]), sys.argv[2] == '1'
DO_ARCHIVE = sys.argv[3] == '1'
ONLY = set(sys.argv[4:])

# ------------------------------------------------------------ menu.yml parser
# Reads the simple structure used by the menu (title / url / children, any depth).
# Written by hand so PyYAML is not needed.
def unquote(v):
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'':
        return v[1:-1].replace('\\"', '"') if v[0] == '"' else v[1:-1].replace("''", "'")
    return v

def parse_menu(text):
    root, stack = [], []                      # stack: (dash indent, item)
    for n, line in enumerate(text.split('\n'), 1):
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        m = re.match(r'^(\s*)-\s+title:\s*(.*)$', line)
        if m:
            d = len(m.group(1))
            item = {'title': unquote(m.group(2)), 'url': None, 'children': []}
            while stack and stack[-1][0] >= d:
                stack.pop()
            (stack[-1][1]['children'] if stack else root).append(item)
            stack.append((d, item))
            continue
        m = re.match(r'^\s+url:\s*(.*)$', line)
        if m and stack:
            stack[-1][1]['url'] = unquote(m.group(1))
            continue
        if re.match(r'^\s+children:\s*$', line) and stack:
            continue
        raise SystemExit('menu.yml line %d not understood: %s' % (n, line.strip()))
    return root

def walk(items):
    for it in items:
        yield it
        yield from walk(it['children'])

# ------------------------------------------------------------ rendering
LANG_RE = re.compile(r'^(Chinese\s*[–—-]\s*(Simplified|Traditional)|French|Spanish|Portuguese|Japanese)$')

def link(it):
    return '[%s](%s)' % (it['title'], it['url']) if it['url'] else it['title']

def render(items, depth=0):
    lines = []
    for it in items:
        langs = [c for c in it['children'] if LANG_RE.match(c['title']) and not c['children'] and c['url']]
        rest = [c for c in it['children'] if c not in langs]
        line = '  ' * depth + '- ' + link(it)
        if langs:
            line += ' (translations: ' + ', '.join(link(c) for c in langs) + ')'
        lines.append(line)
        lines += render(rest, depth + 1)
    return lines

# ------------------------------------------------------------ page lookup
def page_for(url):
    path = url.strip('/')
    for cand in ((path + '.md', path + '/index.md') if path else ('index.md',)):
        if os.path.isfile(os.path.join(ROOT, cand)):
            return cand
    return None

def replace_block(body, heading, new_lines, add_if_missing=True):
    lines = body.split('\n')
    try:
        i = next(k for k, l in enumerate(lines) if re.fullmatch(re.escape(heading) + r'\s*', l))
    except StopIteration:
        if not add_if_missing:
            return body, 'missing'
        return body.rstrip('\n') + '\n\n' + heading + '\n\n' + '\n'.join(new_lines) + '\n', 'added'
    j = i + 1
    while j < len(lines) and not lines[j].strip():
        j += 1
    k = j
    while k < len(lines) and (re.match(r'^\s*[-*+]\s', lines[k]) or re.match(r'^\s+\S', lines[k])):
        k += 1
    # keep a blank line between the list and whatever follows
    tail = lines[k:]
    new = lines[:i + 1] + [''] + new_lines + (([''] + tail) if tail and tail[0].strip() else tail)
    return '\n'.join(new), 'updated'

# ------------------------------------------------------------ main
with open(os.path.join(ROOT, '_data', 'menu.yml'), encoding='utf-8') as f:
    menu = parse_menu(f.read())

years = {}
for it in walk(menu):
    m = re.fullmatch(r'/dhawards(\d{4})/', it['url'] or '')
    if m and it['children']:
        years.setdefault(m.group(1), []).append(it)

if not years:
    raise SystemExit('No year entries with children found in menu.yml')
if ONLY and not ONLY <= set(years):
    print('warning: not in menu (skipped): ' + ', '.join(sorted(ONLY - set(years))))

changed = unchanged = 0
problems = []

def commit(rel, old, new, how):
    """Write (or, in a dry run, show) one changed file; returns True if it changed."""
    if not new.endswith('\n'):
        new += '\n'
    if new == old:
        return False
    print('%s: %s' % (rel, how))
    if DRY:
        sys.stdout.writelines(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                                   'a/' + rel, 'b/' + rel, n=1))
    else:
        with open(os.path.join(ROOT, rel), 'w', encoding='utf-8', newline='') as f:
            f.write(new)
    return True

def read_page(rel):
    with open(os.path.join(ROOT, rel), encoding='utf-8', newline='') as f:
        return f.read()

for y in sorted(years):
    if ONLY and y not in ONLY:
        continue
    variants = years[y]
    chosen = variants[0]
    lines = render(chosen['children'])
    for other in variants[1:]:
        if render(other['children']) != lines:
            problems.append('%s appears in the menu more than once with different contents; used the first (top-most) one' % y)
    for it in walk(chosen['children']):
        if it['url'] and it['url'].startswith('/') and not it['url'].startswith('//') \
                and not it['url'].startswith('/assets/') and not page_for(it['url']):
            problems.append('menu entry "%s" points at %s, which has no page' % (it['title'], it['url']))
    rel = 'dhawards%s/index.md' % y
    if not os.path.isfile(os.path.join(ROOT, rel)):
        problems.append('%s does not exist; skipped' % rel)
        continue
    old = read_page(rel)
    new, how = replace_block(old, '## Explore DH Awards %s' % y, lines)
    if commit(rel, old, new, how):
        changed += 1
    else:
        unchanged += 1

# ------------------------------------------------------------ archive page
SHORT = {'Call For Nominations': 'Nominations', 'Nominations Committee': 'Committee',
         'Frequently Asked Questions': 'FAQs'}
LANG_SUFFIX_RE = re.compile(r'\s[–—-]\s(French|Spanish|Portuguese|Japanese|Chinese.*)$')

def archive_lines():
    all_years = {}
    for it in walk(menu):
        m = re.fullmatch(r'/dhawards(\d{4})/', it['url'] or '')
        if m and (m.group(1) not in all_years or (it['children'] and not all_years[m.group(1)]['children'])):
            all_years[m.group(1)] = it
    out = []
    for y in sorted(all_years, reverse=True):
        it = all_years[y]
        parts = ['[%s](%s)' % (SHORT.get(c['title'], c['title']), c['url'])
                 for c in it['children'] if c['url'] and not LANG_SUFFIX_RE.search(c['title'])]
        out.append('- **[DH Awards %s](%s)**' % (y, it['url']) + (' – ' + ' · '.join(parts) if parts else ''))
    return sorted(all_years), out

archive_changed = None
if DO_ARCHIVE and not ONLY:
    if not os.path.isfile(os.path.join(ROOT, 'archive.md')):
        problems.append('archive.md does not exist; archive not updated')
    else:
        yrs, alines = archive_lines()
        old = read_page('archive.md')
        new, how = replace_block(old, '## All years', alines, add_if_missing=False)
        if how == 'missing':
            problems.append('archive.md has no "## All years" heading; archive not updated '
                            '(run improve-dhawards-site.sh first, or add that heading yourself)')
        else:
            new = re.sub(r'(covering every year from )\d{4}( to )\d{4}', r'\g<1>%s\g<2>%s' % (yrs[0], yrs[-1]), new)
            archive_changed = commit('archive.md', old, new, how)

print('\n%s %d year page(s); %d already up to date.' % ('Would update' if DRY else 'Updated', changed, unchanged))
if archive_changed is not None:
    print('Archive page: %s' % (('would be updated' if DRY else 'updated') if archive_changed else 'already up to date'))
for p in problems:
    print('warning: ' + p)
PYEOF

python3 -I "$PYFILE" "$REPO" "$DRY_RUN" "$ARCHIVE" ${YEARS[@]+"${YEARS[@]}"}
