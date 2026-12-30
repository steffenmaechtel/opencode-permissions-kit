#!/bin/sh
# rules-audit.sh -- deterministic audit of the rule-meta system
#
# Invariants per internal/records/rules-meta.md ("Audit invariants"):
#   1. every rule unit in an ACTIVE section carries exactly one
#      (RM-NNNN) ref (units = col-0 list items; tables/paragraphs are
#      not units; fenced blocks skipped)
#   2. every ref resolves: internal/rules-meta/<N>/<N>/<N>/RM-NNNN.md
#      exists (bucket = first three ID digits)
#   3. 1:1 -- a meta referenced by two units fails; an active meta
#      without any ref in the scope files fails (orphan)
#   4. filename <-> id: identical; IDs unique; id format RM-NNNN
#   5. the rule: back-ref exists (file + heading anchor) and the
#      quote: prefix is findable -- both sides normalized: code
#      backticks and bold markers stripped, wrapped lines joined,
#      whitespace squeezed; the needle is the quote's first five
#      words (plain-text rendering, the established meta practice).
#      The quote-prefix haystack is fence-skipping BY DECISION
#      (#618 a A2): the needle pairs with rule prose, so fenced
#      content of the rule file is not a pairing target -- unlike
#      inv10's content-inclusive haystack (hay_join); the asymmetry
#      between the two transforms is deliberate, not an oversight.
#      Retired metas are exempt (the retire rule): retirement removes the
#      rule bullet, so neither anchor-quote pairing nor quote
#      findability can hold.
#   6. frontmatter complete, ISO dates, next-revisit >= created,
#      status/interval vocabulary, no duplicate keys (#321: malformed
#      hand edit, the #233 slip class -- FIRST wins canonically where
#      extraction runs ungated; duplicates block)
#   9. approval consistency: reviewed: is set exactly when the review
#      log carries an "approved by maintainer" line of the same date;
#      a bare "reviewed:" line (key without a value) blocks -- approval
#      membership is key-presence-with-value (#233). Amendment state
#      (#333): an approved meta whose newest state event is an
#      amendment must carry amended: <date> paired with an amendment
#      log line of that date -- the order-aware last event decides
#      same-day ties (approve-then-amend re-queues, amend-then-approve
#      is the fresh approval). Never-approved metas carry no amended:.
#      An amendment line is a dated log line carrying the standalone
#      word "amended" -- subject prefixes ("rationale amended") count,
#      glued tokens ("amendedness") and lines opening with another
#      event keyword (approved/revisit/created) do not (#337 a A1).
#  10. body-quote parity (#561, the body-rules quote discipline): every
#      double-quoted string in a meta's body (frontmatter and review
#      log excluded; fenced blocks and inline code spans are code,
#      not quotations) is findable -- case-folded, inv5-normalized --
#      in the union of the in-repo file(s) the Source line resolves
#      to (all slash tokens, wrapped paths healed) and the rule:
#      back-ref file. The rule-file leg joins inside the legs gate:
#      with no resolvable Source leg the parity block skips whole
#      (#719 arm b -- external-only Sources quote external text; the
#      unconditional rule-text anchor is inv 5's quote field). The
#      haystack is content-inclusive: fenced
#      blocks of a leg or the rule file are searchable text (#572
#      B4) -- the fence carve-out is quotation-side only, it decides
#      which meta strings are checked, not what the named files may
#      contain. Tokens containing '..' never resolve. A token
#      that resolves to an existing DIRECTORY is ignored (#565) --
#      prose naming a tree, not a file: neither a leg nor unresolved,
#      but REPORTED in the ignored sub-lane so a broken file citation
#      colliding with a directory stays visible (#581 a A1). A Source
#      line whose tokens resolve to nothing, and an unclosed fence,
#      are REPORTED (report-only inv10 lane) -- only a meta whose
#      Source yields no slash token at all (no Source line, or
#      external prose without path-shaped words) is silently exempt
#      (#564 b D2); directory mentions are exempt from checking but
#      never silent. The heal fuses every slash-space: a ' / ' prose
#      separator next to a named path hijacks the leg into one fused
#      token (b D3) -- visible as unresolved unless the fused token
#      resolves to a directory (then the sub-lane carries it); Source
#      lines must not use ' / ' when naming paths. Retired metas are
#      exempt (the inv5 retire class).
#
# Report-only (non-blocking -- overdue is a maintenance signal):
# 7. overdue list sorted by lateness; 8. INDEX.md regenerated on every
#    audit run (python3 + gen-rules-index.py present) -- the bare,
#    date-invariant variant (#527; overdue is stdout-only)
# The Phase-2 pending-unit parking valve (prefix-matched ref-less
# units reported non-blocking) was retired 2026-10-17 when its five
# occupants received metas -- a ref-less unit in an ACTIVE section
# now always blocks.
#
# Scope lives HERE, reviewable (record: "the section allowlist lives
# in the audit script"): SCOPE_FILES are scanned for refs (2, 3);
# ACTIVE_SECTIONS additionally enforce unit refs (1). Phase 3 is
# complete: the agent/ files and AGENTS.md ## Rules are in scope;
# learnings.md stays out (record decision 10).
#
# Exit: 1 on blocking violations (1-6, 9, 10) and [meta-tree] scope
#      errors, 0 otherwise.
# Env: RM_AUDIT_ROOT (run against another tree -- tests),
#      FORCE_TODAY (pin the date for overdue/report checks).

set -u

if [ -n "${RM_AUDIT_ROOT:-}" ]; then
    ROOT=$(cd -- "$RM_AUDIT_ROOT" && pwd) || exit 1
else
    ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd) || exit 1
fi
TODAY=${FORCE_TODAY:-$(date +%F)}
METAS=internal/rules-meta

SCOPE_FILES="AGENTS.md agent/conventions.md agent/test-fidelity.md agent/review-concept.md agent/docs-loop.md agent/gates.md agent/ci-watch.md internal/records/rules-meta.md tests/AGENTS.md"
ACTIVE_SECTIONS="AGENTS.md#rules"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#interactive-prompts-yn"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#script-output-style"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#shell-security-untrusted-input"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#agent-identity-user-and-group"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS tests/AGENTS.md#test-sandbox-unit-suites"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#never-write-pins-unit-suites"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#referencing-review-findings"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#referencing-house-rules-rm-keys"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#fail-loud-detector-sweeps"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#named-cause-failure-guards-shipped-runners"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#rule-file-markdown-structure"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#standing-prose-history-not-rosters"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#wave-record-claims-classes-not-counts"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#shell-semantics-dash-and-posix-sh"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#python3-pipeline-tees-health-probe-fork-cache-degrade"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#docs-code-blocks-paste-safe-commands"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#e2e-arm-authoring-git-writing-arms"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS internal/records/rules-meta.md#revisit-ladder"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS internal/records/rules-meta.md#the-main-rule"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS internal/records/rules-meta.md#meta-format-v12"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS internal/records/rules-meta.md#open-defaults-the-pilot-validates-them"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/test-fidelity.md#3-terminology-test-doubles-and-fidelity"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/test-fidelity.md#4-patterns-that-close-the-gaps"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/test-fidelity.md#6-checklist-for-new-kit-code"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#review-scope-snapshot-and-diff"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#the-pr-native-loop"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#the-loop-and-the-stop-rule"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#round-typing-and-tiering"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#review-tracks-shipped-and-non-shipped"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#curation-and-verification"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#reviewer-freshness"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#the-round-comment-contract"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#fixes-close-classes-not-sites"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#render-output-findings-the-convergence-frontier"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#who-records-what"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#finding-provenance"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#verification-duty"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#suites-are-the-standing-review"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#parallel-reviewer-agents"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#the-pre-release-review-cycle"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/review-concept.md#release-gate"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/gates.md#the-wave-tail-pr-ci-watch"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/ci-watch.md#the-native-watch"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/ci-watch.md#the-wrapper-the-start-phase"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/ci-watch.md#interpreting-the-watch-exit"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/ci-watch.md#tolerated-red-lanes"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/ci-watch.md#the-empty-run-list"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/docs-loop.md#what-doc-waves-owe-beyond-the-ordinary-loop"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/docs-loop.md#promotion-recurrence-is-the-gate"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/docs-loop.md#when-a-docs-wave-runs"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/docs-loop.md#hygiene-the-monthly-sweep"
ACTIVE_SECTIONS="$ACTIVE_SECTIONS agent/conventions.md#referencing-reflection-topics"

WORK=$(mktemp -d /tmp/rules-audit.XXXXXX) || exit 1
trap 'rm -rf "$WORK" || true' EXIT
V=$WORK/violations
: >"$V"
OVER=$WORK/overdue
: >"$OVER"
UNRES=$WORK/inv10report
: >"$UNRES"
DIRS=$WORK/inv10dirs
: >"$DIRS"

block() { printf '[inv%s] %s\n' "$1" "$2" >>"$V"; }

# ---------------------------------------------------------------- helpers
date_ok() { # ISO + plausible ranges
    case $1 in
        [0-9][0-9][0-9][0-9]-[0-1][0-9]-[0-3][0-9]) ;;
        *) return 1 ;;
    esac
    _m=${1#*-}
    _m=${_m%%-*}
    _d=${1##*-}
    [ "$_m" -ge 1 ] && [ "$_m" -le 12 ] && [ "$_d" -ge 1 ] && [ "$_d" -le 31 ]
}

iso_lt() { # iso_lt a b -- true when date a sorts before date b
    awk -v a="$1" -v b="$2" 'BEGIN { exit !(a < b) }'
}

norm_join() { # file -> single line, ` and * stripped, ws squeezed
    awk 'BEGIN { ORS = "" }
        /^```/ { fence = !fence; next }
        fence { next }
        { gsub(/`/, ""); gsub(/\*/, ""); printf "%s ", $0 }' "$1" |
        tr -s ' \t' ' '
}

hay_join() { # file -> single line for the inv10 haystack -- fenced
    # blocks KEPT (#572 B4): the haystack is content-inclusive, a
    # body quote may cite text that lives in a fenced block of a
    # Source leg or the rule file. "Code is not quotation" is
    # meta-side extraction semantics only, and inline spans were
    # always searchable here (backticks stripped, content kept) --
    # dropping fenced lines was that carve-out leaking into the
    # haystack builder. norm_join (fence-skipping) stays inv5's
    # quote-findability transform: the quote: needle pairs with
    # rule prose -- the two transforms' asymmetry is deliberate
    # (see inv 5's spec note, #618 a A2).
    awk 'BEGIN { ORS = "" }
        { gsub(/`/, ""); gsub(/\*/, ""); printf "%s ", $0 }' "$1" |
        tr -s ' \t' ' '
}

first5() { # quote -> first five words (or fewer)
    set -f
    # shellcheck disable=SC2086  # intentional word split
    set -- $1
    set +f
    _n=""
    _i=0
    for _w in "$@"; do
        _i=$((_i + 1))
        [ $_i -gt 5 ] && break
        _n="${_n:+$_n }$_w"
    done
    printf '%s' "$_n"
}

fm_get() { # file key -> value ('' when absent; ONE paired quote
    # layer stripped, same normalization as gen-rules-index.py and the
    # other shell extractors, #317 d D1). Duplicate keys: FIRST wins
    # here (head -1, the canonical rule); the audit blocks them (#321).
    sed -n '2,/^---$/p' "$1" | sed -n "s/^$2:[[:space:]]*//p" | head -1 |
        sed "s/^\([\"']\)\(.*\)\1$/\2/"
}

# ------------------------------------------- pass 1: scope files (1, 2, 3)
REFS=$WORK/refs
: >"$REFS"
UNITS=$WORK/units
: >"$UNITS"
HEADS=$WORK/heads
: >"$HEADS"

for f in $SCOPE_FILES; do
    [ -f "$ROOT/$f" ] || {
        block 2 "scope file missing: $f"
        continue
    }
    awk -v fname="$f" -v act="$ACTIVE_SECTIONS" '
        BEGIN {
            n = split(act, a, " ")
            for (i = 1; i <= n; i++) active[a[i]] = 1
            fence = 0; insec = 0; unitopen = 0; hasref = 0; buf = ""
        }
        function flush() {
            if (unitopen && !hasref) {
                gsub(/ +/, " ", buf)
                printf "UNIT\t%s#%s\t%s\n", fname, sec, substr(buf, 1, 70)
            }
            unitopen = 0; buf = ""; hasref = 0
        }
        /^```/ { fence = !fence; flush(); next }
        fence { next }
        /^#{1,6}[ \t]/ {
            h = $0; sub(/^#+[ \t]+/, "", h); sub(/[ \t]*#*$/, "", h)
            tmp = tolower(h)
            gsub(/[^a-z0-9 -]/, "", tmp)
            gsub(/^ +| +$/, "", tmp); gsub(/ +/, " ", tmp); gsub(/ /, "-", tmp)
            printf "HEAD\t%s\t%s\n", fname, tmp
            flush()
            insec = ((fname "#" tmp) in active) ? 1 : 0
            sec = tmp
            next
        }
        {
            if (match($0, /\(RM-[0-9][0-9][0-9][0-9]\)/)) {
                r = substr($0, RSTART + 1, RLENGTH - 2)
                printf "REF\t%s\t%s\t%d\t%s\n", r, fname, FNR, $0
            }
        }
        !insec { next }
        /^\|/ { flush(); next }
        /^[-*] / || /^[0-9]+\. / {
            flush(); unitopen = 1; buf = $0
            hasref = ($0 ~ /\(RM-[0-9][0-9][0-9][0-9]\)/) ? 1 : 0
            next
        }
        unitopen {
            buf = buf " " $0
            if ($0 ~ /\(RM-[0-9][0-9][0-9][0-9]\)/) hasref = 1
            next
        }
        END { flush() }
    ' "$ROOT/$f" | while IFS='	' read -r tag rest; do
        case $tag in
            REF) printf '%s\n' "$rest" >>"$REFS" ;;
            UNIT) printf '%s\n' "$rest" >>"$UNITS" ;;
            HEAD) printf '%s\n' "$rest" >>"$HEADS" ;;
        esac
    done
done

# invariant 1: ref-less units in active sections
while IFS='	' read -r _loc _text; do
    [ -n "$_loc" ] || continue
    block 1 "$_loc -- unit without (RM-NNNN) ref: ${_text}"
done <"$UNITS"

# invariant 2: refs resolve
cut -f1 "$REFS" | sort -u | while IFS= read -r r; do
    digs=${r#RM-}
    d1=$(printf '%s' "$digs" | cut -c1)
    d2=$(printf '%s' "$digs" | cut -c2)
    d3=$(printf '%s' "$digs" | cut -c3)
    b="$METAS/$d1/$d2/$d3"
    if [ ! -f "$ROOT/$b/$r.md" ]; then
        block 2 "$r -- no meta at $b/$r.md (ref via $(grep -m1 "^$r	" "$REFS" | cut -f2))"
    fi
done

# invariant 3 (a): no meta referenced twice
cut -f1 "$REFS" | sort | uniq -d | while IFS= read -r r; do
    block 3 "$r -- referenced by more than one unit"
done

# ------------------------------------------------------ pass 2: meta files
# (invariants 3b, 4, 5, 6, 7, 9 -- single loop over the tree)
IDS=$WORK/ids
: >"$IDS"
# #232: the meta worklist is built ONCE with find's stderr captured --
# a partially unreadable meta tree BLOCKS (a silently shorter worklist
# would audit a scope nobody chose); both loops below read $METALIST.
# #323: the pipeline rc (sort's) is observed too -- a sort write
# failure (e.g. ENOSPC on the worklist target) leaves a partial or
# empty worklist with an EMPTY finderr; the finderr gate alone is
# blind to it.
METALIST=$WORK/metas
if ! find "$ROOT/$METAS" -type f -name 'RM-*.md' 2>"$WORK/finderr" |
    LC_ALL=C sort >"$METALIST"; then
    printf '[meta-tree] worklist pipeline failed (find/sort rc) -- audit scope may be partial\n' \
        >>"$V"
fi
if [ -s "$WORK/finderr" ]; then
    sed 's/^/[meta-tree] /' "$WORK/finderr" >>"$V"
    printf '[meta-tree] find reported errors under %s -- audit scope may be partial\n' \
        "$METAS" >>"$V"
fi
while IFS= read -r m; do
    rel=${m#"$ROOT"/}
    base=$(basename "$m" .md)

    # 4: filename <-> id, id format
    id=$(fm_get "$m" id)
    case $id in
        RM-[0-9][0-9][0-9][0-9]) ;;
        *)
            block 4 "$rel -- bad id field: '$id'"
            id=""
            ;;
    esac
    [ "$id" = "$base" ] || block 4 "$rel -- filename != id '$id'"
    [ -n "$id" ] && printf '%s\n' "$id" >>"$IDS"

    # 6: frontmatter completeness + dates + vocabulary
    for k in id rule quote created status revisit-interval next-revisit; do
        v=$(fm_get "$m" "$k")
        [ -n "$v" ] || block 6 "$rel -- missing frontmatter field: $k"
    done
    # 6 (#321): duplicate frontmatter keys are malformed hand edits --
    # they used to split the three extractors (shell head -1 = first
    # wins, gen-rules-index overwrite = last wins); they block now.
    dups=$(sed -n '2,/^---$/p' "$m" |
        sed -n 's/^\([A-Za-z-][A-Za-z-]*\):.*/\1/p' |
        LC_ALL=C sort | uniq -d)
    if [ -n "$dups" ]; then
        printf '%s\n' "$dups" | while IFS= read -r k; do
            block 6 "$rel -- duplicate frontmatter key: $k"
        done
    fi
    created=$(fm_get "$m" created)
    nrev=$(fm_get "$m" next-revisit)
    amended=$(fm_get "$m" amended)
    date_ok "$created" || block 6 "$rel -- created not an ISO date: '$created'"
    date_ok "$nrev" || block 6 "$rel -- next-revisit not an ISO date: '$nrev'"
    if [ -n "$amended" ]; then
        date_ok "$amended" ||
            block 6 "$rel -- amended not an ISO date: '$amended'"
    fi
    if date_ok "$created" && date_ok "$nrev"; then
        iso_lt "$nrev" "$created" && block 6 "$rel -- next-revisit $nrev before created $created"
    fi
    st=$(fm_get "$m" status)
    case $st in active | retired) ;; *) block 6 "$rel -- bad status: '$st'" ;; esac
    iv=$(fm_get "$m" revisit-interval)
    case $iv in 1m | 6m | 1y | 2y) ;; *) block 6 "$rel -- bad revisit-interval: '$iv'" ;; esac

    # 7: overdue (report-only)
    if [ "$st" = active ] && date_ok "$nrev" && iso_lt "$nrev" "$TODAY"; then
        printf '%s\t%s\n' "$nrev" "$base" >>"$OVER"
    fi

    # 5: rule back-ref file + anchor + quote prefix findable
    # (retired metas are exempt: the rule bullet is gone, so the
    # quote cannot be findable -- the retire exemption)
    if [ "$st" != retired ]; then
        rule=$(fm_get "$m" rule)
        tpath=${rule%%#*}
        tanch=${rule#*#}
        [ -z "$tanch" ] && tanch="__none__"
        if [ ! -f "$ROOT/$tpath" ]; then
            block 5 "$rel -- rule target missing: $tpath"
        else
            if ! grep -qF "$tpath	$tanch" "$HEADS"; then
                block 5 "$rel -- anchor '$tanch' not a heading in $tpath"
            fi
            quote=$(fm_get "$m" quote)
            needle=$(first5 "$quote")
            hay=$(norm_join "$ROOT/$tpath")
            case $hay in
                *"$needle"*) ;;
                *) block 5 "$rel -- quote prefix not findable (normalized): '$needle'" ;;
            esac
        fi
    fi

    # 10 (#561): body-quote parity, the body-rules quote
    # discipline -- quoted
    # strings in meta bodies exist verbatim somewhere nameable. Code
    # is not quotation (fences + inline spans dropped before quote
    # extraction -- quotation-side only; the haystack KEEPS fenced
    # content, #572 B4); haystack = the UNION of every in-repo file the
    # Source line resolves to (all slash tokens; a path wrapped over
    # a line break heals -- the wrap space after a slash fuses) plus
    # the rule back-ref file, all inv5-normalized and case-folded
    # (the #561 spec constraint: sentence-initial caps differ
    # corpus-wide); tokens containing '..' never resolve (reads stay
    # rooted under $ROOT); a token resolving to an existing
    # DIRECTORY is ignored -- prose naming a tree, not a file
    # (#565) -- but listed in the ignored sub-lane, so a broken file
    # citation colliding with a directory stays visible (#581 a A1).
    # A Source line whose tokens resolve to
    # NOTHING is REPORTED (report-only lane, inv10 report): external
    # sources name no in-repo path, but a broken, prose-adopted or
    # dot-dot token is visible instead of silently exempt -- as is a
    # meta without a Source line carrying an odd (unclosed) fence,
    # which would amputate the body. Only a meta whose Source tail
    # yields no slash token at all stays silently exempt (#564 b D2)
    # -- directory mentions are exempt from checking but never
    # silent; the heal's slash-space fusion is a documented boundary
    # (#564 b D3 -- the fused token is visible as unresolved unless
    # it resolves to a directory, where the sub-lane carries it);
    # retired metas are exempt (the inv5 retire class).
    if [ "$st" != retired ]; then
        bj=$WORK/body.join
        bflag=$WORK/body.flag
        : >"$bflag"
        awk -v flag="$bflag" '
            function emit(l) { gsub(/`/, "", l); gsub(/\*/, "", l); printf "%s ", l }
            BEGIN { fm = 0; fence = 0; stop = 0 }
            /^---$/ { fm++; next }
            fm < 2 { next }
            /^```/ { fence = !fence; next }
            fence { next }
            /^## Review log/ { stop = 1 }
            stop { next }
            {
                l = $0
                while (match(l, /`[^`]*`/))
                    l = substr(l, 1, RSTART - 1) substr(l, RSTART + RLENGTH)
                emit(l)
            }
            END { if (fence) printf "odd fence" > flag }
        ' "$m" | tr -s ' \t' ' ' >"$bj"
        stail=$(sed -n 's/.*Source://p' "$bj" | sed 's|/ |/|g')
        legs=""
        unres=""
        dirtoks=""
        for tok in $(printf '%s\n' "$stail" |
            grep -o '[A-Za-z0-9_./-]*/[A-Za-z0-9_./-]*[A-Za-z0-9]'); do
            case $tok in
                *..*) unres="$unres $tok" ;;
                *) if [ -f "$ROOT/$tok" ]; then
                    legs="$legs $tok"
                elif [ -d "$ROOT/$tok" ]; then
                    # directory mention (#565): prose naming a tree,
                    # not a file -- neither a parity leg (unusable as
                    # a haystack) nor unresolved (the path exists).
                    # REPORTED in the ignored sub-lane (#581 a A1):
                    # a broken file citation colliding with a
                    # directory stays visible instead of vanishing.
                    dirtoks="$dirtoks $tok"
                else
                    unres="$unres $tok"
                fi ;;
            esac
        done
        # legs gate (#719 arm b): the rule-file leg joins INSIDE -- a
        # Source with no resolvable leg skips body parity entirely;
        # the unconditional rule-text anchor is inv 5's quote field.
        if [ -n "$legs" ]; then
            hay=""
            for leg in $legs; do hay=$hay$(hay_join "$ROOT/$leg"); done
            [ -f "$ROOT/$tpath" ] && hay=$hay$(hay_join "$ROOT/$tpath")
            hay=$(printf '%s' "$hay" | tr '[:upper:]' '[:lower:]')
            legsmsg=$(printf '%s' "$legs" | sed 's/^ //; s/ /, /g')
            grep -o '"[^"]*"' "$bj" | sed 's/^"//; s/"$//' |
                while IFS= read -r bq; do
                    [ -n "$bq" ] || continue
                    nq=$(printf '%s' "$bq" | tr '[:upper:]' '[:lower:]')
                    case $hay in
                        *"$nq"*) ;;
                        *) block 10 "$rel -- body quote not in '$legsmsg' or rule file: \"$bq\"" ;;
                    esac
                done
        fi
        [ -n "$unres" ] &&
            printf '%s -- unresolved Source token(s):%s\n' "$base" "$unres" >>"$UNRES"
        [ -n "$dirtoks" ] &&
            printf '%s -- directory mention (ignored):%s\n' "$base" "$dirtoks" >>"$DIRS"
        [ -s "$bflag" ] &&
            printf '%s -- odd (unclosed) fence: body amputated from quote extraction\n' "$base" >>"$UNRES"
    fi

    # 9: approval consistency (field <=> review-log line, same date --
    # any approval line counts: re-approvals after edits are legal)
    reviewed=$(fm_get "$m" reviewed)
    if [ -n "$reviewed" ]; then
        sed -n '/^## Review log/,$p' "$m" |
            grep -qE "^- $reviewed approved by maintainer" ||
            block 9 "$rel -- reviewed '$reviewed' but no approval log line of that date"
    elif sed -n '2,/^---$/p' "$m" | grep -qE '^reviewed:[[:space:]]*$'; then
        # #233: membership is key-presence-with-value -- a bare
        # 'reviewed:' line is a malformed hand edit, not an approval.
        block 9 "$rel -- bare 'reviewed:' line (key without a value): membership is key-presence-with-value"
    else
        logdate=$(sed -n '/^## Review log/,$p' "$m" |
            grep -oE "^- [0-9]{4}-[0-9]{2}-[0-9]{2} approved by maintainer" |
            head -1 | sed 's/^- //; s/ .*//')
        [ -n "$logdate" ] && block 9 "$rel -- approval log line '$logdate' but no reviewed field"
    fi

    # 9 (#333): the amendment state machine -- order-aware on the log,
    # because dates cannot decide same-day ties. The last state event
    # (approval or amendment line) is what the frontmatter must express:
    # an amendment in that spot on an approved meta requires an amended:
    # field of that date; any newer state event makes the field stale
    # (a later approval -- drop it; a newer amendment -- bump it).
    # Amendment vocabulary (#337 a A1): a dated log line carrying the
    # STANDALONE word "amended" -- canonical "- DATE amended -- ...",
    # subject-prefixed "- DATE rationale amended ..." counts (corpus
    # precedent), glued tokens ("amendedness") do not. Lines opening
    # with another event keyword (approved by maintainer / revisit /
    # created) are never amendment events, whatever their free text
    # says; pairing is string-compared, so no field value reaches a
    # regex operand.
    evst=$(sed -n '/^## Review log/,$p' "$m" | awk -v want="$amended" '
        function amendev(i) {
            if ($3 == "approved" && $4 == "by" && $5 == "maintainer") return 0
            if ($3 == "revisit" || $3 == "created") return 0
            for (i = 3; i <= NF; i++)
                if ($i ~ /^amended([,.;:]*)$/) return 1
            return 0
        }
        /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] / {
            if ($3 == "approved" && $4 == "by" && $5 == "maintainer") {
                last = "approved " $2
            } else if (amendev()) {
                last = "amended " $2
                if (want != "" && $2 == want) paired = 1
            }
        }
        END {
            if (last != "") print last
            if (paired) print "paired"
        }
    ')
    lastev=$(printf '%s\n' "$evst" | sed -n 1p)
    case $evst in
        *paired*) paired=1 ;;
        *) paired=0 ;;
    esac
    if [ -n "$amended" ]; then
        if date_ok "$amended"; then
            if [ -z "$reviewed" ]; then
                block 9 "$rel -- amended '$amended' but no approval before it (amended: is amendment-after-approval only)"
            elif [ "$paired" -ne 1 ]; then
                block 9 "$rel -- amended '$amended' but no amendment log line of that date"
            elif [ "$lastev" != "amended $amended" ]; then
                block 9 "$rel -- stale amended '$amended': newest state event is ${lastev:-none}"
            fi
        fi
    elif [ -n "$reviewed" ]; then
        case $lastev in
            amended*)
                block 9 "$rel -- amended after approval (${lastev#amended }) but no amended: field (renders approved while re-approval is pending, #333)"
                ;;
        esac
    fi
done <"$METALIST"

# 4: IDs unique
LC_ALL=C sort "$IDS" | uniq -d | while IFS= read -r r; do
    block 4 "duplicate id: $r"
done

# 3 (b): orphans -- active metas never referenced in the scope files
# (#325 a A1, #323 class): a sort write failure here shrinks refids
# with an EMPTY finderr and false-flags every active meta as an
# orphan (grep -qxF cannot tell an empty file from "no refs") -- the
# orphan check is skipped on failure (untrustworthy input) and the
# run blocks through $V, same channel as the worklist gate above.
if ! cut -f1 "$REFS" | sort -u >"$WORK/refids"; then
    printf '[meta-tree] refids pipeline failed (cut/sort rc) -- orphan check skipped, audit scope may be partial\n' \
        >>"$V"
else
    while IFS= read -r m; do
        base=$(basename "$m" .md)
        st=$(fm_get "$m" status)
        [ "$st" = active ] || continue
        grep -qxF "$base" "$WORK/refids" || block 3 "$base -- active meta without a ref (orphan)"
    done <"$METALIST"
fi

# ------------------------------------------------ 8: INDEX regeneration
# (#318 a A1): never regenerate from a partial walk -- a run whose
# walk was partial (find errors above) must not refresh the INDEX.
# (#323, pr-325 a A3): regen still runs on other blocked runs (sort
# rc, inv blocks) -- the INDEX walk is independent of the worklist.
# (#572 B5): the regen is STAGED -- the generator writes to a
# dot-prefixed temp BESIDE the INDEX and only a successful run is
# mv'd into place (same filesystem, atomic rename): a generator die
# (structural meta errors) or a write failure (ENOSPC) can no longer
# leave a truncated INDEX behind, closing the old warn-without-
# restore shape. A hard kill between stage and mv leaves at most a
# stray dot-temp the walks never see (find -name 'RM-*.md'; the
# generator's digit-dir walk; no gen-sums roots) -- it is NOT
# self-cleaning: each run stages at its own mktemp-random name
# (unguessable -- the concurrency guard), so remove strays manually
# after a kill. (#969 B4, pr-01025 a M1): the old PID-suffix name was
# predictable in this group-writable checkout -- a symlink-plant
# target the whole staging span wrote through (the #356 shape, the
# sibling sites' guard). mktemp closes the name; the two [ -L ]
# rechecks below close the span's dereferencing acts (per-act
# pairing, the #1023 pointer-span standard).
# (#527): the regen runs BARE, no FORCE_TODAY -- the committed INDEX
# is the date-invariant variant the parity gate pins (bare generator
# run). Passing TODAY here wrote the Overdue variant whenever metas
# were overdue, and the next make test rejected the tree with a
# misleading hand-edit message. Overdue stays stdout-only (inv 7).
if [ -s "$WORK/finderr" ]; then
    echo "INDEX not regenerated (meta-tree walk reported errors)"
elif [ -x "$(command -v python3)" ] && [ -f "$ROOT/scripts/gen-rules-index.py" ]; then
    stidx=""
    # Mode preservation (#976 a S1, the #819 class): the staged rename
    # must not ride the invoker umask past the committed INDEX's mode --
    # record it now, chmod the staging temp before the mv. A stat
    # failure skips the regen (never an empty mode for chmod); first
    # generation (no committed INDEX yet) defaults to the house 664,
    # the group-read shape kit-managed checkouts rely on.
    _idx_mode="664"
    if [ -f "$ROOT/$METAS/INDEX.md" ] && ! _idx_mode="$(stat -c %a "$ROOT/$METAS/INDEX.md")"; then
        echo "warning: cannot read the INDEX.md mode -- not regenerating" >&2
        _idx_mode=""
    fi
    if [ -z "$_idx_mode" ]; then
        : # stat failure already warned above -- previous INDEX kept
    elif ! stidx="$(mktemp "$ROOT/$METAS/.INDEX.staged.XXXXXX")"; then
        stidx=""
        echo "warning: cannot create the INDEX staging temp (mktemp failed) -- INDEX not regenerated" >&2
    elif ! python3 "$ROOT/scripts/gen-rules-index.py" --output "$stidx" \
        >/dev/null 2>&1; then
        rm -f "$stidx" || true
        echo "warning: INDEX regeneration failed (structural meta errors or write failure) -- INDEX untouched" >&2
    elif cmp -s "$stidx" "$ROOT/$METAS/INDEX.md" 2>/dev/null; then
        rm -f "$stidx" || true # byte-identical: nothing to replace
    elif [ -L "$stidx" ]; then
        # #969 B4: the generator span is a whole-interpreter window --
        # a swap planted at the temp's name during it must be refused
        # before the chmod/mv acts dereference the name (chmod
        # relabels the victim, mv -f lands the LINK at INDEX.md). rm
        # removes the LINK only (rm never follows); this check's own
        # check->act window stays the house residual (the Makefile
        # sums recipe / doctor-core pairing).
        rm -f "$stidx" || true
        echo "warning: the staged INDEX temp turned into a symlink mid-write -- not replacing INDEX.md" >&2
    elif ! chmod "$_idx_mode" "$stidx"; then
        rm -f "$stidx" || true
        echo "warning: cannot set mode $_idx_mode on the staged INDEX -- previous INDEX kept" >&2
    elif [ -L "$stidx" ] || [ -d "$ROOT/$METAS/INDEX.md" ]; then
        # #969 B4: the second recheck pairs the chmod->mv residual
        # window and the destination's shape -- a directory swapped
        # onto the INDEX name makes mv succeed by moving the temp
        # INSIDE it (POSIX rename, the doctor-core #356 a B2 shape).
        rm -f "$stidx" || true # removes the LINK only, never the swap's target
        echo "warning: the staged INDEX temp changed shape mid-stage -- not replacing INDEX.md" >&2
    elif mv -f "$stidx" "$ROOT/$METAS/INDEX.md"; then
        echo "INDEX regenerated (was stale)"
    else
        rm -f "$stidx" || true
        echo "warning: INDEX replace failed -- previous INDEX kept" >&2
    fi
else
    echo "warning: python3 or gen-rules-index.py unavailable -- INDEX not regenerated"
fi

# ------------------------------------------------------------- summary
nv=$(wc -l <"$V" | tr -d ' ')
no=$(wc -l <"$OVER" | tr -d ' ')

if [ "$no" -gt 0 ]; then
    echo "overdue metas (maintenance signal, not blocking):"
    LC_ALL=C sort "$OVER" | while IFS='	' read -r d r; do echo "  $r (due $d)"; done
fi

if [ -s "$UNRES" ]; then
    echo "inv10 unresolved (report-only, non-blocking):"
    sort "$UNRES" | sed 's/^/  /'
fi

if [ -s "$DIRS" ]; then
    echo "inv10 directory mentions (ignored, report-only):"
    sort "$DIRS" | sed 's/^/  /'
fi

if [ "$nv" -gt 0 ]; then
    echo "rules-audit: $nv blocking violation(s), $no overdue"
    cat "$V"
    exit 1
fi
echo "rules-audit: 0 blocking violations, $no overdue"
