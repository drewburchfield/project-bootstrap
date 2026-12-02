#!/usr/bin/env bash
# parse-pr-comments.sh - Extract and categorize PR comments from external tools and reviewers
# Usage: ./parse-pr-comments.sh <pr-number>
#
# Reads conversation comments, review summaries, and inline review comments,
# groups them by author, and counts severity markers per author. Works on the
# macOS system bash (3.2): all grouping happens in jq.

set -euo pipefail

PR_NUMBER="${1:-}"

if [ -z "$PR_NUMBER" ]; then
  echo "Usage: $0 <pr-number>"
  echo "Example: $0 12"
  exit 1
fi

BLUE='\033[0;34m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
NC='\033[0m'

fetch_failed() {
  echo "Error: Could not fetch PR #$PR_NUMBER"
  echo "Check that:"
  echo "  1. PR exists"
  echo "  2. You have access to the repository"
  echo "  3. gh CLI is authenticated (gh auth status)"
  exit 1
}

echo "Fetching comments from PR #$PR_NUMBER..."

if ! VIEW=$(gh pr view "$PR_NUMBER" --json comments,reviews 2>/dev/null); then
  fetch_failed
fi
# Inline review comments (where Devin, CodeRabbit and others post findings).
if ! INLINE=$(gh api --paginate "repos/{owner}/{repo}/pulls/$PR_NUMBER/comments" 2>/dev/null); then
  fetch_failed
fi

# One flat list of {author, body}, inline comments included.
ALL=$(jq -n --argjson v "$VIEW" --argjson i "$(echo "$INLINE" | jq -s 'add // []')" '
  [ ($v.comments[]? | {author: .author.login, body: .body}),
    ($v.reviews[]?  | select((.body // "") != "") | {author: .author.login, body: .body}),
    ($i[]?          | {author: .user.login, body: .body}) ]')

COMMENT_COUNT=$(echo "$ALL" | jq 'length')
if [ "$COMMENT_COUNT" -eq 0 ]; then
  echo "No comments found on PR #$PR_NUMBER"
  exit 0
fi
echo "Found $COMMENT_COUNT comment(s)"
echo ""

# Categorize and group by author in jq. Every comment from an author is kept.
GROUPED=$(echo "$ALL" | jq '
  def external: test("devin|coderabbit|renovate|dependabot|sonarcloud|codecov|github-advanced-security|snyk-bot|gitguardian"; "i");
  def agent: test("\\[(code-reviewer|silent-failure-hunter|code-simplifier|comment-analyzer|pr-test-analyzer|type-design-analyzer)\\]");
  def count($re): [scan($re)] | length;
  map(. + {category: (if (.body | agent) then "agent" elif (.author | external) then "external" else "manual" end)})
  | group_by(.category)
  | map({key: .[0].category, value: (group_by(.author) | map({
      author: .[0].author,
      comments: length,
      body: (map(.body) | join("\n")),
    }))})
  | from_entries
  | {external: (.external // []), agent: (.agent // []), manual: (.manual // [])}
  | .external |= map(. + {
      critical: (.body | count("🔴|CRITICAL|BLOCKER")),
      high:     (.body | count("🟠|⚠️|HIGH|MAJOR")),
      medium:   (.body | count("🟡|MEDIUM|MODERATE")),
      low:      (.body | count("🔵|💡|🔍|LOW|INFO")),
      positive: (.body | count("✅|POSITIVE|LGTM"))})
  | .agent |= map(. + {agents: ([.body | scan("\\[(code-reviewer|silent-failure-hunter|code-simplifier|comment-analyzer|pr-test-analyzer|type-design-analyzer)\\]")[0]] | group_by(.) | map({name: .[0], findings: length}))})
')

echo "========================================="
echo "PR #$PR_NUMBER Comment Analysis"
echo "========================================="
echo ""

N_EXTERNAL=$(echo "$GROUPED" | jq '.external | length')
N_AGENT=$(echo "$GROUPED" | jq '.agent | length')
N_MANUAL=$(echo "$GROUPED" | jq '.manual | length')

if [ "$N_EXTERNAL" -gt 0 ]; then
  echo -e "${BLUE}📡 External Automated Tools ($N_EXTERNAL tool(s))${NC}"
  echo ""
  echo "$GROUPED" | jq -r '.external[] |
    "  [\(.author)] \(.comments) comment(s)",
    (if .critical > 0 then "    🔴 Critical: \(.critical)" else empty end),
    (if .high > 0 then "    🟠 High: \(.high)" else empty end),
    (if .medium > 0 then "    🟡 Medium: \(.medium)" else empty end),
    (if .low > 0 then "    🔵 Low: \(.low)" else empty end),
    (if .positive > 0 then "    ✅ Positive: \(.positive)" else empty end),
    ""'
fi

if [ "$N_AGENT" -gt 0 ]; then
  echo -e "${YELLOW}🤖 pr-review-toolkit Agents ($N_AGENT author(s))${NC}"
  echo ""
  echo "$GROUPED" | jq -r '.agent[] | "  [\(.author)]", (.agents[] | "    [\(.name)]: \(.findings) finding(s)"), ""'
fi

if [ "$N_MANUAL" -gt 0 ]; then
  echo -e "${GREEN}👤 Manual Reviewers ($N_MANUAL reviewer(s))${NC}"
  echo ""
  echo "$GROUPED" | jq -r '.manual[] | "  [\(.author)] \(.comments) comment(s)", "    \(.body | split("\n")[:3] | join(" ") | .[:80])...", ""'
fi

echo "========================================="
echo "Summary"
echo "========================================="
echo ""
echo "Total Comments: $COMMENT_COUNT"
echo "  - External Tools: $N_EXTERNAL"
echo "  - Agent Reviews: $N_AGENT"
echo "  - Manual Reviewers: $N_MANUAL"
echo ""

OUT="${TMPDIR:-/tmp}/pr-${PR_NUMBER}-findings.json"
jq -n --argjson pr "$PR_NUMBER" --argjson total "$COMMENT_COUNT" --argjson g "$GROUPED" \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{pr_number: $pr, total_comments: $total,
    external_tools: ($g.external | length), agent_reviews: ($g.agent | length), manual_reviews: ($g.manual | length),
    external: ($g.external | map(del(.body))), timestamp: $ts}' > "$OUT"
echo "Findings exported to: $OUT"
