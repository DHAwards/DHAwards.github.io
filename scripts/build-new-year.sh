#!/usr/bin/env bash
#
# build-new-year.sh
#
# Sets up a new DH Awards year by copying the previous year's pages, and later
# releases the pages that must not go live early.
#
# Usage:
#   scripts/build-new-year.sh [options] [new]              set up a new year (default command)
#   scripts/build-new-year.sh [options] release-voting [YEAR]
#   scripts/build-new-year.sh [options] release-results [YEAR]
#
# Commands:
#   new              STAGE 1 goes live at once: index, nominations (+ translations),
#                    committee and FAQs are written to dhawardsYYYY/.
#                    STAGE 2 (voting-announcement + translations, voting) and
#                    STAGE 3 (results, statistics) are written as TEMPLATES to
#                    _pending/dhawardsYYYY/, which is added to .gitignore so they
#                    cannot be committed early. The menu is rotated (see below).
#   release-voting   Moves the stage 2 pending files into dhawardsYYYY/, adds their
#                    menu entries (to every copy of that year's menu item), then
#                    offers to run update-year-pages.sh.
#   release-results  The same for stage 3 (results, statistics).
#                    Both release commands REFUSE to move anything while a TODO
#                    marker remains in the pending files, and list every one.
#
# Options:
#   -C, --repo DIR            The site repository (default: the folder above this script).
#   -n, --dry-run             Show what would happen (menu changes as a diff); write nothing.
#   -y, --yes                 Answer yes to the "run update-year-pages.sh?" question.
#       --git-add             Run 'git add' on the new/changed files (otherwise you are
#                             asked, or reminded when there is no terminal).
#       --no-update           Do not offer to run update-year-pages.sh.
#   -h, --help                Show this help.
#
# Options for 'new' (anything not given is asked for):
#       --year YYYY           The year to create (default: latest year + 1).
#       --from YYYY           The year to copy from (default: the latest earlier year).
#       --nominations-close D Call-for-nominations close date, ISO YYYY-MM-DD.
#       --voting-close D      Voting close date, ISO YYYY-MM-DD.
#       --form-url URL        The new Google Form for nominations.
#
# What "new" does with the text:
#   * Year: 'DH Awards 2026', '/dhawards2026/' links, '**2026**' and 'in 2026**' are
#     moved to the new year; links to the year before ('/dhawards2025/statistics',
#     'statistics for the previous year') move up by one as well. Any other bare
#     mention of the old year (e.g. 'Previous to 2026 the website ...') is LEFT ALONE
#     and listed at the end so you can check it.
#   * Dates: every ISO date in the nominations pages becomes the nominations close;
#     every ISO date in the voting-announcement pages and voting page becomes the
#     voting close (English pages and all translations). The old month and day
#     are never copied.
#   * Nominations pages: the old Google Form link is replaced by the new URL.
#   * Each file's front-matter 'date:' is set to the time it was made (and again
#     when a pending file is released).
#   * If the previous year has no file yet (e.g. no voting.md because that year's
#     voting has not happened), the nearest earlier year that has one is used.
#
# Menu (_data/menu.yml):
#   The new year is added at top level after the previous two years, the oldest
#   top-level year drops off the top level, and every earlier year is also in the
#   Archive (a missing one is copied there). Translations stay in the menu as
#   children. Release commands insert the new entries, in order, into every copy
#   of the year's menu item (top level and Archive). Existing entries are never
#   duplicated, so every command can be repeated safely.
#
# Safe to run repeatedly: existing files are never overwritten (delete one and
# re-run to regenerate it), and nothing is added to the menu or .gitignore twice.
#
# Requirements: bash and python3 (3.8+, standard library only); git is optional.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CMD=""
REPO=""
DRY_RUN=0
ASSUME_YES=0
GIT_ADD=0
NO_UPDATE=0
YEAR=""
FROM=""
NOM_CLOSE=""
VOTE_CLOSE=""
FORM_URL=""

die() { echo "error: $*" >&2; exit 1; }
usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
  case "$1" in
    new|release-voting|release-results)
                      [ -z "$CMD" ] || die "only one command may be given (got '$CMD' and '$1')"; CMD="$1" ;;
    -C|--repo)        [ $# -ge 2 ] || die "$1 needs a value"; REPO="$2"; shift ;;
    -n|--dry-run)     DRY_RUN=1 ;;
    -y|--yes)         ASSUME_YES=1 ;;
    --git-add)        GIT_ADD=1 ;;
    --no-update)      NO_UPDATE=1 ;;
    --year)           [ $# -ge 2 ] || die "$1 needs a value"; YEAR="$2"; shift ;;
    --from)           [ $# -ge 2 ] || die "$1 needs a value"; FROM="$2"; shift ;;
    --nominations-close) [ $# -ge 2 ] || die "$1 needs a value"; NOM_CLOSE="$2"; shift ;;
    --voting-close)   [ $# -ge 2 ] || die "$1 needs a value"; VOTE_CLOSE="$2"; shift ;;
    --form-url)       [ $# -ge 2 ] || die "$1 needs a value"; FORM_URL="$2"; shift ;;
    -h|--help)        usage; exit 0 ;;
    [0-9][0-9][0-9][0-9]) YEAR="$1" ;;
    -*)               die "unknown option: $1 (try --help)" ;;
    *)                die "unknown argument: $1 (try --help)" ;;
  esac
  shift
done
CMD="${CMD:-new}"

[ -n "$REPO" ] || REPO="$SCRIPT_DIR/.."
[ -d "$REPO" ] || die "not a directory: $REPO"
REPO="$(cd "$REPO" && pwd)"
[ -f "$REPO/_data/menu.yml" ] || die "$REPO has no _data/menu.yml (is this the site repository?)"
command -v python3 >/dev/null || die "python3 is required"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' || die "python3 3.8 or newer is required"
[ -z "$YEAR" ] || case "$YEAR" in [0-9][0-9][0-9][0-9]) ;; *) die "--year must be a four-digit year, got: $YEAR" ;; esac
[ -z "$FROM" ] || case "$FROM" in [0-9][0-9][0-9][0-9]) ;; *) die "--from must be a four-digit year, got: $FROM" ;; esac

PYFILE="$(mktemp "${TMPDIR:-/tmp}/dhawards-newyear.XXXXXX")"
MANIFEST="$(mktemp "${TMPDIR:-/tmp}/dhawards-manifest.XXXXXX")"
trap 'rm -f "$PYFILE" "$MANIFEST"' EXIT

cat > "$PYFILE" <<'PYEOF'
import datetime, difflib, os, re, sys

cmd, ROOT, YEAR_ARG, FROM_ARG, NOM, VOTE, FORM, DRY_ARG, MANIFEST = sys.argv[1:10]
ROOT = os.path.abspath(ROOT)
DRY = DRY_ARG == '1'
NOW = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%S+00:00')
PENDING = '_pending'

touched = []          # repo-relative paths a 'git add' should cover
notes = []            # things to look at afterwards

# ------------------------------------------------------------------ file helpers
def full(rel):
    return os.path.join(ROOT, rel)

def read(rel):
    with open(full(rel), encoding='utf-8', newline='') as f:
        return f.read()

def write(rel, text):
    if not text.endswith('\n'):
        text += '\n'
    if DRY:
        return
    os.makedirs(os.path.dirname(full(rel)), exist_ok=True)
    with open(full(rel), 'w', encoding='utf-8', newline='') as f:
        f.write(text)

def touch(rel):
    if not rel.startswith(PENDING + '/') and rel not in touched:
        touched.append(rel)

def year_dirs():
    out = []
    for d in os.listdir(ROOT):
        m = re.fullmatch(r'dhawards(\d{4})', d)
        if m and os.path.isdir(full(d)):
            out.append(int(m.group(1)))
    return sorted(out)

def say(msg=''):
    print(msg)

# ------------------------------------------------------------------ text rules
def split_front(text):
    m = re.match(r'^---\n.*?\n---\n', text, re.S)
    return (text[:m.end()], text[m.end():]) if m else ('', text)

def year_sub(text, S, N):
    """Move the year S (the source file's year) to N.  Links to the year before S
    move up with it.  Only unmistakable "this year" patterns are touched."""
    def url(m):
        y = int(m.group(1))
        if y == S:
            return 'dhawards%d' % N
        if y == S - 1:
            return 'dhawards%d' % (N - 1)
        return m.group(0)
    text = re.sub(r'(?<![A-Za-z0-9])dhawards(\d{4})(?!\d)', url, text)
    text = re.sub(r'(?i)(DH Awards[\s*　〉)）(（:：]{0,8})(?<!\d)%d(?![\d-])' % S,
                  lambda m: m.group(1) + str(N), text)
    text = re.sub(r'\*\*%d\*\*' % S, '**%d**' % N, text)
    text = re.sub(r'(?<=\bin )%d(?=\*\*)' % S, str(N), text)
    return text

DATE_RE = re.compile(r'(?<![\w/.:=?#&-])(\d{4}-\d{2}-\d{2})(?![\w/-]|\.\w)')
FORM_RE = re.compile(r'https://(?:forms\.gle/[\w-]+|docs\.google\.com/forms/[^\s)>\]]+)')

def set_dates(body, new):
    old = []
    def sub(m):
        old.append(m.group(1))
        return new
    return DATE_RE.sub(sub, body), old

def fix_front(front, S, N):
    front = year_sub(front, S, N)
    return re.sub(r'(?m)^date:.*$', "date: '%s'" % NOW, front)

def simple(text, S, N, kind=None, name=''):
    """Copy with the year moved on, and (kind 'nom' / 'vote') dates and form replaced."""
    front, body = split_front(text)
    front = fix_front(front, S, N)
    body = year_sub(body, S, N)
    if kind == 'nom':
        body, old = set_dates(body, NOM)
        if not old:
            notes.append('%s: no ISO date found, so the nominations close date was not added' % name)
        elif len(set(old)) > 1:
            notes.append('%s: had several different dates (%s); all became %s' % (name, ', '.join(sorted(set(old))), NOM))
        body, k = FORM_RE.subn(FORM, body)
        if not k:
            notes.append('%s: no Google Form link found to replace' % name)
    elif kind == 'vote':
        body, old = set_dates(body, VOTE)
        if not old:
            notes.append('%s: no ISO date found, so the voting close date was not added' % name)
        elif len(set(old)) > 1:
            notes.append('%s: had several different dates (%s); all became %s' % (name, ', '.join(sorted(set(old))), VOTE))
    return front + body

def stale_years(text, S, N, name):
    """Bare mentions of the old year that the rules above deliberately left alone."""
    front, body = split_front(text)
    skip = re.compile(r'https?://[^\s)>\]]+|\]\(/[^)]*\)|/[\w./-]*dhawards\d+[\w./-]*')
    for i, line in enumerate(text.split('\n'), 1):
        if line.startswith('date:') or 'TODO' in line:
            continue
        clean = skip.sub(' ', line)
        for m in re.finditer(r'(?<![\d/-])(%d|%d)(?![\d-])' % (S, S - 1), clean):
            a = max(0, m.start() - 35)
            notes.append('%s:%d: still mentions %s: ...%s...' % (name, i, m.group(1), clean[a:m.end() + 25].strip()))
            break

# ------------------------------------------------------------------ templates
def todo_assets(line):
    return re.sub(r'/assets/uploads/[^\s)\]]+', '/assets/uploads/TODO-image.png', line)

def sections(lines):
    """Split into (intro_lines, [(heading_line, block_lines)]) at '## ' headings."""
    idx = [i for i, l in enumerate(lines) if l.startswith('## ')]
    if not idx:
        return lines, []
    secs = []
    for k, i in enumerate(idx):
        end = idx[k + 1] if k + 1 < len(idx) else len(lines)
        secs.append((lines[i], lines[i + 1:end]))
    return lines[:idx[0]], secs

def strip_blank(lines):
    while lines and not lines[-1].strip():
        lines = lines[:-1]
    while lines and not lines[0].strip():
        lines = lines[1:]
    return lines

def voting_template(text, S, N):
    front, body = split_front(text)
    front = fix_front(front, S, N)
    body = year_sub(body, S, N)
    lines = body.split('\n')
    vote_i = next((i for i, l in enumerate(lines)
                   if re.match(r'^#\s', l) and ('forms.gle' in l or 'google.com/forms' in l or 'Vote Here' in l)), None)
    if vote_i is not None:
        lines = lines[:vote_i]
    intro, secs = sections(lines)
    intro, _ = set_dates('\n'.join(intro), VOTE)
    out = ['<!-- TODO: list the nominated resources under each category (one per line, as "Title: <https://...>"), '
           'check the categories against the nominations page, and put the voting form URL at the bottom. '
           'Delete every TODO (including this comment) before running: scripts/build-new-year.sh release-voting -->',
           '']
    out += strip_blank(intro.split('\n')) + ['']
    for head, _block in secs:
        out += [head, '', '- TODO: add the nominated resources for this category', '']
    out += ['# ***[Vote Here: ](https://forms.gle/TODO)*** <https://forms.gle/TODO>']
    return front + '\n'.join(out)

def results_template(text, S, N):
    front, body = split_front(text)
    front = fix_front(front, S, N)
    body = year_sub(body, S, N)
    intro, secs = sections(body.split('\n'))
    out = ['<!-- TODO: fill in the winners and runners-up for each category, add the winner icons, and make '
           'the category list match the voting page. Delete every TODO (including this comment) before running: '
           'scripts/build-new-year.sh release-results -->', '']
    out += strip_blank(intro) + ['']
    for head, block in secs:
        out += [head, '']
        img = next((l for l in block if l.startswith('[![')), None)
        if img:
            out += [todo_assets(img), '']
        out += ['- **Winner:** TODO', '- **1st Runner Up:** TODO', '- **2nd Runner Up:** TODO',
                '- **Other Nominees (alphabetically):**', '    - TODO', '']
    return front + '\n'.join(strip_blank(out))

def table_template(rows):
    cells = lambda r: [c.strip() for c in r.strip().strip('|').split('|')]
    is_sep = lambda cs: all(re.fullmatch(r':?-{3,}:?', c) for c in cs)
    num = lambda c: bool(re.fullmatch(r'[\d,.\s%]+', c)) and any(ch.isdigit() for ch in c)
    header = cells(rows[0])
    if any(num(c) for c in header):          # label | number tables: keep the labels
        out = []
        for r in rows:
            cs = cells(r)
            out.append(r if is_sep(cs) else '| ' + ' | '.join('TODO' if (num(c) or c == '') else c for c in cs) + ' |')
        return out
    return rows[:2] + ['| ' + ' | '.join(['TODO'] * len(header)) + ' |']   # data tables: one placeholder row

def stats_template(text, S, N):
    front, body = split_front(text)
    front = fix_front(front, S, N)
    body = year_sub(body, S, N)
    out = ['<!-- TODO: replace every TODO with this year\'s figures and images (keep or edit the explanatory '
           'text). Delete every TODO (including this comment) before running: '
           'scripts/build-new-year.sh release-results -->', '']
    lines = body.split('\n')
    i = 0
    while i < len(lines):
        if lines[i].lstrip().startswith('|'):
            j = i
            while j < len(lines) and lines[j].lstrip().startswith('|'):
                j += 1
            out += table_template(lines[i:j])
            i = j
            continue
        out.append(todo_assets(lines[i]))
        i += 1
    return front + '\n'.join(strip_blank(out))

# ------------------------------------------------------------------ menu entries
LANGS = {'chinese-simplified': 'Chinese – Simplified', 'chinese-traditional': 'Chinese – Traditional'}
ORDER = ['nominations', 'voting-announcement', 'voting', 'results', 'statistics', 'committee', 'faqs']
STAGES = {
    1: [('nominations', 'Call For Nominations', 'nominations'), ('committee', 'Nominations Committee', None),
        ('faqs', 'Frequently Asked Questions', None)],
    2: [('voting-announcement', 'Voting Announcement', 'voting-announcement'), ('voting', 'Voting', None)],
    3: [('results', 'Results', None), ('statistics', 'Statistics', None)],
}

def entries_for(year, stage, rels):
    """Menu entries for one stage, from the set of page paths (relative to the year folder)."""
    out = []
    for key, title, sub in STAGES[stage]:
        base = '/dhawards%d/%s/' % (year, key)
        if sub:
            if sub + '/index.md' not in rels:
                continue
            kids = []
            for r in sorted(rels):
                m = re.fullmatch(re.escape(sub) + '/(' + re.escape(sub) + r'-([\w-]+))\.md', r)
                if m:
                    kids.append((LANGS.get(m.group(2), m.group(2).replace('-', ' ').title()),
                                 base + m.group(1) + '/'))
            out.append(dict(key=key, title=title, url=base, children=kids))
        else:
            fq = [r for r in ('faqs.md', 'faqs%d.md' % year) if r in rels] if key == 'faqs' else []
            if key == 'faqs' and fq:
                out.append(dict(key=key, title=title, url='/dhawards%d/%s/' % (year, fq[0][:-3]), children=[]))
            elif key != 'faqs' and key + '.md' in rels:
                out.append(dict(key=key, title=title, url=base, children=[]))
    return out

def render_entry(e, ind):
    out = ['%s- title: "%s"' % (ind, e['title']), '%s  url: "%s"' % (ind, e['url'])]
    if e['children']:
        out.append('%s  children:' % ind)
        for t, u in e['children']:
            out += ['%s    - title: "%s"' % (ind, t), '%s      url: "%s"' % (ind, u)]
    return out

def rank_of(url):
    last = (url or '').strip('/').split('/')[-1]
    last = re.sub(r'^faqs\d{4}$', 'faqs', last)
    return ORDER.index(last) if last in ORDER else 99

# ------------------------------------------------------------------ menu.yml editing
def unq(v):
    v = v.strip()
    return v[1:-1] if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'' else v

def nl(lines):
    return len(lines) - 1 if lines and lines[-1] == '' else len(lines)

def items_at(lines, indent, lo, hi):
    pat = re.compile(r'^ {%d}- title:\s*(.*)$' % indent)
    starts = [i for i in range(lo, hi) if pat.match(lines[i])]
    out = []
    for k, s in enumerate(starts):
        e = starts[k + 1] if k + 1 < len(starts) else hi
        url = None
        for i in range(s + 1, e):
            m = re.match(r'^ {%d}url:\s*(.*)$' % (indent + 2), lines[i])
            if m:
                url = unq(m.group(1))
                break
        out.append(dict(start=s, end=e, title=unq(pat.match(lines[s]).group(1)), url=url))
    return out

def year_of(it):
    m = re.fullmatch(r'/dhawards(\d{4})/', it['url'] or '')
    return int(m.group(1)) if m else None

def top_items(lines):
    return items_at(lines, 0, 0, nl(lines))

def archive_of(lines):
    return next((t for t in top_items(lines) if t['url'] == '/archive/'), None)

def archive_kids(lines):
    a = archive_of(lines)
    return items_at(lines, 4, a['start'] + 1, a['end']) if a else []

def prepare_menu(lines):
    """Repair an Archive entry that belongs to the year block just above it but is indented
    as if it were a year of its own (it would be lost from that year's pages once the year
    leaves the top level); report anything else odd."""
    changed = True
    while changed:
        changed = False
        kids = archive_kids(lines)
        for i, k in enumerate(kids):
            m = re.match(r'/dhawards(\d{4})/.', k['url'] or '')
            if m and year_of(k) is None and i > 0 and year_of(kids[i - 1]) == int(m.group(1)):
                for j in range(k['start'], k['end']):
                    if lines[j].strip():
                        lines[j] = '    ' + lines[j]
                notes.append('_data/menu.yml: the Archive entry "%s" (%s) was indented as a sibling of the years instead '
                             'of sitting under %s; it is now nested under %s' % (k['title'], k['url'], m.group(1), m.group(1)))
                changed = True
                break
    for k in archive_kids(lines):
        if re.match(r'/dhawards(\d{4})/.', k['url'] or '') and year_of(k) is None:
            notes.append('_data/menu.yml line %d: the Archive entry "%s" (%s) is not under a year entry - fix it by hand'
                         % (k['start'] + 1, k['title'], k['url']))
    return lines

def rotate_menu(lines, N, entries):
    # 1. the new year at top level, after the other years
    top = top_items(lines)
    if not any(year_of(t) == N for t in top):
        block = ['- title: "%d"' % N, '  url: "/dhawards%d/"' % N, '  children:']
        for e in entries:
            block += render_entry(e, '    ')
        yrs = [t for t in top if year_of(t)]
        arch = archive_of(lines)
        pos = max(t['end'] for t in yrs) if yrs else (arch['start'] if arch else nl(lines))
        lines[pos:pos] = block
    # 2. every earlier year is also in the Archive
    if archive_of(lines) is None:
        notes.append('_data/menu.yml has no Archive entry; years were not copied into it and the top level was not trimmed')
        return lines
    for y in sorted({year_of(t) for t in top_items(lines) if year_of(t) and year_of(t) < N}, reverse=True):
        t = next(t for t in top_items(lines) if year_of(t) == y)
        kids = archive_kids(lines)
        if any(year_of(k) == y for k in kids):
            continue
        copy = [('    ' + l) if l.strip() else l for l in lines[t['start']:t['end']]]
        older = [k for k in kids if year_of(k) and year_of(k) < y]
        pos = older[0]['start'] if older else archive_of(lines)['end']
        lines[pos:pos] = copy
    # 3. top level keeps only the newest three years
    ys = sorted({year_of(t) for t in top_items(lines) if year_of(t)})
    keep = set(ys[-3:])
    archived = {year_of(k) for k in archive_kids(lines)}
    for t in sorted(top_items(lines), key=lambda t: -t['start']):
        y = year_of(t)
        if y and y not in keep and y in archived:
            del lines[t['start']:t['end']]
    return lines

def add_entries(lines, year, entries):
    """Insert missing entries, in canonical order, into every copy of the year's menu item."""
    locs = [(t, 0) for t in top_items(lines) if year_of(t) == year]
    locs += [(k, 4) for k in archive_kids(lines) if year_of(k) == year]
    if not locs:
        notes.append('_data/menu.yml has no menu entry for %d, so nothing was added to the menu' % year)
        return lines
    for loc, base in sorted(locs, key=lambda x: -x[0]['start']):
        start = loc['start']
        for e in entries:
            end = next(i for i in range(start + 1, nl(lines) + 1)
                       if i == nl(lines) or re.match(r'^ {%d}- title:' % base, lines[i]) or re.match(r'^- title:', lines[i]))
            kids = items_at(lines, base + 4, start + 1, end)
            if any(k['url'] == e['url'] for k in kids):
                continue
            if not kids and not any(re.match(r'^ {%d}children:' % (base + 2), lines[i]) for i in range(start, end)):
                lines.insert(start + 2, ' ' * (base + 2) + 'children:')
                end += 1
            later = [k for k in kids if rank_of(k['url']) > rank_of(e['url'])]
            pos = later[0]['start'] if later else end
            lines[pos:pos] = render_entry(e, ' ' * (base + 4))
    return lines

def commit_menu(old, lines):
    new = '\n'.join(lines)
    if new == old:
        return False
    say('_data/menu.yml: %s' % ('would change' if DRY else 'updated'))
    if DRY:
        sys.stdout.writelines(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                                   'a/_data/menu.yml', 'b/_data/menu.yml', n=1))
    else:
        write('_data/menu.yml', new)
    touch('_data/menu.yml')
    return True

# ------------------------------------------------------------------ the year page's "Explore" list
def explore_lines(entries):
    out = []
    for e in entries:
        line = '- [%s](%s)' % (e['title'], e['url'])
        if e['children']:
            line += ' (translations: ' + ', '.join('[%s](%s)' % c for c in e['children']) + ')'
        out.append(line)
    return out

def replace_block(body, heading, new_lines):
    lines = body.split('\n')
    try:
        i = next(k for k, l in enumerate(lines) if re.fullmatch(re.escape(heading) + r'\s*', l))
    except StopIteration:
        return body.rstrip('\n') + '\n\n' + heading + '\n\n' + '\n'.join(new_lines) + '\n'
    j = i + 1
    while j < len(lines) and not lines[j].strip():
        j += 1
    k = j
    while k < len(lines) and (re.match(r'^\s*[-*+]\s', lines[k]) or re.match(r'^\s+\S', lines[k])):
        k += 1
    tail = lines[k:]
    return '\n'.join(lines[:i + 1] + [''] + new_lines + (([''] + tail) if tail and tail[0].strip() else tail))

# ------------------------------------------------------------------ choosing sources
def find_group(name, start):
    """(source year, [(source rel, dest rel)]) from the latest year <= start that has the page."""
    for y in sorted((y for y in year_dirs() if y <= start), reverse=True):
        d = 'dhawards%d' % y
        if name in ('nominations', 'voting-announcement'):
            if os.path.isfile(full('%s/%s/index.md' % (d, name))):
                fs = sorted(f for f in os.listdir(full('%s/%s' % (d, name))) if f.endswith('.md'))
                return y, [('%s/%s' % (name, f),) * 2 for f in fs]
        elif name == 'faqs':
            for c in ('faqs.md', 'faqs%d.md' % y):
                if os.path.isfile(full('%s/%s' % (d, c))):
                    return y, [(c, 'faqs.md')]
        elif os.path.isfile(full('%s/%s.md' % (d, name))):
            return y, [(name + '.md',) * 2]
    return None

KIND = {'nominations': 'nom', 'voting-announcement': 'vote'}
TEMPLATE = {'voting': voting_template, 'results': results_template, 'statistics': stats_template}

def make_text(name, text, S, N, label):
    if name in TEMPLATE:
        return TEMPLATE[name](text, S, N)
    return simple(text, S, N, KIND.get(name), label)

def process(name, N, start, root, results):
    """Create the files of one group under root ('' = live, '_pending/' = pending).
    Returns the destination paths (relative to the year folder) that exist afterwards."""
    found = find_group(name, start)
    if not found:
        say('  ! no earlier year has %s - skipped' % name)
        notes.append('%s: no earlier year has this page, so it was not created' % name)
        return set()
    S, pairs = found
    if S != start:
        say('  note: dhawards%d has no %s; using dhawards%d as the source' % (start, name, S))
    have = set()
    for src, dst in pairs:
        have.add(dst)
        rel = '%sdhawards%d/%s' % (root, N, dst)
        live = 'dhawards%d/%s' % (N, dst)
        if os.path.exists(full(rel)):
            say('  = %s (exists, left alone)' % rel)
            continue
        if root and os.path.exists(full(live)):
            say('  = %s (already released, left alone)' % live)
            continue
        text = make_text(name, read('dhawards%d/%s' % (S, src)), S, N, rel)
        results.append((rel, text, S))
        say('  %s %s%s' % ('~' if DRY else '+', rel, '   (from dhawards%d)' % S if S != N - 1 else ''))
    return have

def commit_files(results, N, explore=None):
    for rel, text, S in results:
        if explore is not None and rel == 'dhawards%d/index.md' % N:
            text = replace_block(text, '## Explore DH Awards %d' % N, explore)
        write(rel, text)
        touch(rel)
        stale_years(text, S, N, rel)

# ------------------------------------------------------------------ commands
def ensure_gitignore():
    rel = '.gitignore'
    cur = read(rel) if os.path.isfile(full(rel)) else ''
    if any(l.strip() in ('_pending/', '/_pending/', '_pending', '/_pending') for l in cur.split('\n')):
        return
    new = cur + ('' if not cur or cur.endswith('\n') else '\n') + '# Stage 2/3 pages not yet released (see scripts/build-new-year.sh)\n_pending/\n'
    say('.gitignore: %s _pending/' % ('would add' if DRY else 'added'))
    write(rel, new)
    touch(rel)

def cmd_defaults():
    ys = year_dirs()
    y = int(YEAR_ARG) if YEAR_ARG else (max(ys) + 1 if ys else datetime.date.today().year)
    nom = datetime.date(y, 12, 31)
    print('YEAR=%d' % y)
    print('NOM=%s' % nom.isoformat())
    print('VOTE=%s' % (nom + datetime.timedelta(days=38)).isoformat())

def cmd_new():
    N = int(YEAR_ARG)
    ys = year_dirs()
    prior = [y for y in ys if y < N]
    if not prior and not FROM_ARG:
        sys.exit('error: no earlier year found to copy from')
    start = int(FROM_ARG) if FROM_ARG else max(prior)
    if start >= N:
        sys.exit('error: --from (%d) must be earlier than the new year (%d)' % (start, N))
    if not os.path.isdir(full('dhawards%d' % start)):
        sys.exit('error: dhawards%d does not exist' % start)
    say('%s DH Awards %d from DH Awards %d%s' % ('Dry run:' if DRY else 'Creating', N, start,
        ' (resuming: dhawards%d already exists)' % N if N in ys else ''))
    say('  nominations close %s, voting close %s' % (NOM, VOTE))
    results1, results2, results3 = [], [], []
    say('\nStage 1 - live now:')
    have1 = set()
    for g in ('nominations', 'committee', 'faqs', 'index'):
        have1 |= process(g, N, start, '', results1)
    say('\nStage 2 - pending templates (not published, not committed):')
    have2 = set()
    for g in ('voting-announcement', 'voting'):
        have2 |= process(g, N, start, PENDING + '/', results2)
    say('\nStage 3 - pending templates (not published, not committed):')
    for g in ('results', 'statistics'):
        process(g, N, start, PENDING + '/', results3)
    # stage 1 pages that already exist on disk count for the menu and the Explore list
    entries = entries_for(N, 1, have1 | set(live_rel_files(N)))
    say()
    commit_files(results1, N, explore_lines(entries))
    commit_files(results2, N)
    commit_files(results3, N)
    ensure_gitignore()
    old = read('_data/menu.yml')
    lines = old.split('\n')
    lines = prepare_menu(lines)
    lines = rotate_menu(lines, N, entries)
    lines = add_entries(lines, N, entries)
    commit_menu(old, lines)

def pending_stage_files(Y, stage):
    names = ['voting-announcement', 'voting'] if stage == 2 else ['results', 'statistics']
    out = []
    base = '%s/dhawards%d' % (PENDING, Y)
    for n in names:
        if n == 'voting-announcement':
            d = '%s/%s' % (base, n)
            if os.path.isdir(full(d)):
                out += ['%s/%s' % (d, f) for f in sorted(os.listdir(full(d))) if f.endswith('.md')]
        elif os.path.isfile(full('%s/%s.md' % (base, n))):
            out.append('%s/%s.md' % (base, n))
    return out

def cmd_release(stage):
    label = 'release-voting' if stage == 2 else 'release-results'
    if YEAR_ARG:
        Y = int(YEAR_ARG)
    else:
        cands = [y for y in year_dirs_pending() if pending_stage_files(y, stage)]
        if not cands:
            sys.exit('Nothing to release: there are no pending stage %d files in %s/. (Run "build-new-year.sh new" first, '
                     'or the pages are already live.)' % (stage, PENDING))
        Y = max(cands)
    files = pending_stage_files(Y, stage)
    live_dir = 'dhawards%d' % Y
    if not files:
        live = [r for r in live_rel_files(Y)]
        have = {r for r in live}
        if any(entries_for(Y, stage, have)):
            say('Stage %d of DH Awards %d is already live - nothing to do.' % (stage, Y))
            return
        sys.exit('Nothing to release: there are no pending stage %d files for %d in %s/.' % (stage, Y, PENDING))
    if not os.path.isdir(full(live_dir)):
        sys.exit('error: %s does not exist; run "build-new-year.sh new --year %d" first' % (live_dir, Y))
    # refuse while TODO markers remain
    todos = []
    for f in files:
        for i, line in enumerate(read(f).split('\n'), 1):
            if re.search(r'\bTODO\b', line):
                todos.append('  %s:%d: %s' % (f, i, line.strip()[:110]))
    if todos:
        print('REFUSING to %s: %d TODO marker(s) remain in the pending files. Fix or remove them, then run it again:' % (label, len(todos)))
        print('\n'.join(todos))
        sys.exit(2)
    clash = [f for f in files if os.path.exists(full(f.replace(PENDING + '/', '', 1)))]
    if clash:
        print('REFUSING to %s: these live files already exist and would be overwritten:' % label)
        print('\n'.join('  ' + f.replace(PENDING + '/', '', 1) for f in clash))
        sys.exit(2)
    say('%s stage %d for DH Awards %d:' % ('Dry run:' if DRY else 'Releasing', stage, Y))
    for f in files:
        dest = f.replace(PENDING + '/', '', 1)
        text = read(f)
        text = re.sub(r"(?m)^date:.*$", "date: '%s'" % NOW, text, count=1)
        say('  %s %s -> %s' % ('~' if DRY else '>', f, dest))
        if not DRY:
            write(dest, text)
            os.remove(full(f))
        touch(dest)
    if not DRY:
        for d in sorted({os.path.dirname(f) for f in files}, key=len, reverse=True):
            try:
                os.rmdir(full(d))
            except OSError:
                pass
        try:
            os.rmdir(full('%s/dhawards%d' % (PENDING, Y)))
        except OSError:
            pass
    if stage == 3 and not os.path.isfile(full('%s/voting.md' % live_dir)):
        notes.append('the voting page for %d is not live yet (run release-voting)' % Y)
    rels = set(live_rel_files(Y)) | {f.split('/', 2)[2] for f in files}
    old = read('_data/menu.yml')
    lines = old.split('\n')
    lines = prepare_menu(lines)
    lines = add_entries(lines, Y, entries_for(Y, stage, rels))
    commit_menu(old, lines)

def year_dirs_pending():
    d = full(PENDING)
    out = []
    if os.path.isdir(d):
        for n in os.listdir(d):
            m = re.fullmatch(r'dhawards(\d{4})', n)
            if m:
                out.append(int(m.group(1)))
    return sorted(out)

def live_rel_files(Y):
    base = full('dhawards%d' % Y)
    out = []
    for dp, _, fs in os.walk(base):
        for f in fs:
            out.append(os.path.relpath(os.path.join(dp, f), base).replace(os.sep, '/'))
    return out

# ------------------------------------------------------------------ main
if cmd == 'defaults':
    cmd_defaults()
    sys.exit(0)
if cmd == 'new':
    cmd_new()
elif cmd == 'release-voting':
    cmd_release(2)
elif cmd == 'release-results':
    cmd_release(3)
else:
    sys.exit('unknown command ' + cmd)

if notes:
    say('\nPlease check:')
    for n in notes:
        say('  - ' + n)
if not DRY:
    with open(MANIFEST, 'w', encoding='utf-8') as f:
        f.write('\n'.join(touched) + ('\n' if touched else ''))
PYEOF

# ---------------------------------------------------------------- helpers
run_py() { python3 -I "$PYFILE" "$1" "$REPO" "$YEAR" "$FROM" "$NOM_CLOSE" "$VOTE_CLOSE" "$FORM_URL" "$DRY_RUN" "$MANIFEST"; }
interactive() { [ -t 0 ]; }
valid_date() {
  [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  python3 -I -c 'import datetime,sys; datetime.date.fromisoformat(sys.argv[1])' "$1" 2>/dev/null
}
confirm() {   # confirm "question" Y|N   (default answer)
  local def="${2:-Y}" ans hint
  [ "$ASSUME_YES" = 1 ] && return 0
  interactive || return 1
  [ "$def" = Y ] && hint="Y/n" || hint="y/N"
  read -r -p "$1 [$hint] " ans || return 1
  ans="${ans:-$def}"
  case "$ans" in [Yy]*) return 0 ;; *) return 1 ;; esac
}
ask() {       # ask "question" default -> echoes the answer
  local ans
  read -r -p "$1${2:+ [$2]}: " ans || die "no answer given"
  echo "${ans:-$2}"
}

# ---------------------------------------------------------------- new: gather the inputs
if [ "$CMD" = new ]; then
  eval "$(run_py defaults | sed 's/^/D_/')"        # D_YEAR, D_NOM, D_VOTE
  if [ -z "$YEAR" ]; then
    interactive || die "give --year (and the dates and form URL) when there is no terminal"
    YEAR="$(ask "Year to create" "$D_YEAR")"
  fi
  case "$YEAR" in [0-9][0-9][0-9][0-9]) ;; *) die "year must be four digits, got: $YEAR" ;; esac
  eval "$(run_py defaults | sed 's/^/D_/')"        # defaults again, now for this year

  if [ -z "$NOM_CLOSE" ]; then
    interactive || die "give --nominations-close YYYY-MM-DD when there is no terminal"
    while :; do
      NOM_CLOSE="$(ask "Call-for-nominations close date (YYYY-MM-DD)" "$D_NOM")"
      valid_date "$NOM_CLOSE" && break; echo "  not a valid ISO date (YYYY-MM-DD)" >&2
    done
  fi
  valid_date "$NOM_CLOSE" || die "--nominations-close must be a valid ISO date (YYYY-MM-DD), got: $NOM_CLOSE"

  if [ -z "$VOTE_CLOSE" ]; then
    interactive || die "give --voting-close YYYY-MM-DD when there is no terminal"
    D_VOTE="$(python3 -I -c 'import datetime,sys; print((datetime.date.fromisoformat(sys.argv[1])+datetime.timedelta(days=38)).isoformat())' "$NOM_CLOSE")"
    while :; do
      VOTE_CLOSE="$(ask "Voting close date (YYYY-MM-DD)" "$D_VOTE")"
      valid_date "$VOTE_CLOSE" && break; echo "  not a valid ISO date (YYYY-MM-DD)" >&2
    done
  fi
  valid_date "$VOTE_CLOSE" || die "--voting-close must be a valid ISO date (YYYY-MM-DD), got: $VOTE_CLOSE"
  [[ "$VOTE_CLOSE" > "$NOM_CLOSE" ]] || die "the voting close ($VOTE_CLOSE) must be after the nominations close ($NOM_CLOSE)"

  if [ -z "$FORM_URL" ]; then
    interactive || die "give --form-url when there is no terminal"
    while :; do
      FORM_URL="$(ask "URL of the new Google Form for nominations" "")"
      [ -n "$FORM_URL" ] && break
    done
  fi
  case "$FORM_URL" in https://*) ;; *) die "--form-url must start with https://, got: $FORM_URL" ;; esac
  case "$FORM_URL" in
    https://forms.gle/*|https://docs.google.com/forms/*) ;;
    *) echo "warning: $FORM_URL does not look like a Google Form link (forms.gle/... or docs.google.com/forms/...)" >&2 ;;
  esac
fi

# ---------------------------------------------------------------- do the work
if ! run_py "$CMD"; then
  exit 1
fi

[ "$DRY_RUN" = 1 ] && { echo; echo "Dry run: nothing was written."; exit 0; }

CHANGED=()
while IFS= read -r f; do [ -n "$f" ] && CHANGED+=("$f"); done < "$MANIFEST"
if [ ${#CHANGED[@]} -eq 0 ]; then
  echo; echo "Nothing to do - everything is already in place."
  exit 0
fi

# ---------------------------------------------------------------- update-year-pages.sh
UPDATER="$REPO/scripts/update-year-pages.sh"
if [ "$NO_UPDATE" = 0 ]; then
  echo
  if [ ! -f "$UPDATER" ]; then
    echo "note: $UPDATER not found; run your update-year-pages.sh yourself."
  elif confirm "Run scripts/update-year-pages.sh now (refreshes the year pages and the archive from the menu)?" Y; then
    bash "$UPDATER" "$REPO"
    if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      while IFS= read -r f; do
        [ -n "$f" ] && CHANGED+=("$f")
      done < <(git -C "$REPO" ls-files -m -o --exclude-standard -- archive.md 'dhawards*/index.md' 'dhawards*/*/index.md')
    fi
  else
    echo "Skipped. Run it when you are ready:  bash scripts/update-year-pages.sh \"$REPO\""
  fi
fi

# ---------------------------------------------------------------- git add
mapfile -t CHANGED < <(printf '%s\n' "${CHANGED[@]}" | sort -u)
echo
if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if [ "$GIT_ADD" = 1 ] || confirm "Run 'git add' on these ${#CHANGED[@]} new/changed file(s) now?" N; then
    git -C "$REPO" add -- "${CHANGED[@]}"
    echo "Staged ${#CHANGED[@]} file(s) with git add. Review with 'git status', then commit."
  else
    echo "Remember to stage the new/changed files (nothing under _pending/ will be added):"
    echo "  git add ${CHANGED[*]}"
  fi
else
  echo "This is not a git repository here. When you commit, remember to 'git add' these files:"
  printf '  %s\n' "${CHANGED[@]}"
fi

case "$CMD" in
  new) cat <<EOF

Next steps:
  * Edit the committee and FAQ pages by hand (they are live already).
  * When voting is ready, fill in the TODOs in _pending/dhawards$YEAR/voting.md, then run:
        scripts/build-new-year.sh release-voting $YEAR
  * After the results, fill in the TODOs in _pending/dhawards$YEAR/results.md and statistics.md, then run:
        scripts/build-new-year.sh release-results $YEAR
  * _pending/ is ignored by git, so back it up if you will be away from this checkout.
EOF
  ;;
esac
