#!/usr/bin/env bash
# Post a CI result to Discord as an embed.
# Env: DISCORD_WEBHOOK_URL (secret; skipped if empty), SUBJECT (e.g. "Build & test"),
#      STATUS (success|failure), OK_WORD (default "passed"), DETAIL_FILE (code block text),
#      PR_URL/PR_NUM/PR_TITLE/BRANCH/HEAD_SHA (optional; PR looked up from the commit if
#      PR_URL is unset), EXTRA_NAME/EXTRA_VALUE (optional extra field),
#      GITHUB_* (provided by Actions), GH_TOKEN, DRY_RUN=1 to print instead of send.
set -uo pipefail

if [ -z "${DISCORD_WEBHOOK_URL:-}" ] && [ -z "${DRY_RUN:-}" ]; then
  echo "DISCORD_WEBHOOK_URL not set; skipping Discord notification."
  exit 0
fi

repo="${GITHUB_REPOSITORY:-nerajchand/kubernetes-event-exporter}"
sha="${HEAD_SHA:-${GITHUB_SHA:-unknown}}"
run_url="${GITHUB_SERVER_URL:-https://github.com}/${repo}/actions/runs/${GITHUB_RUN_ID:-0}"
actor="${GITHUB_ACTOR:-unknown}"
commit_subject="$(git log -1 --pretty=%s 2>/dev/null || echo "$sha")"

pr_url="${PR_URL:-}"; pr_num="${PR_NUM:-}"; pr_title="${PR_TITLE:-}"
if [ -z "$pr_url" ]; then
  pr_json="$(gh api "repos/${repo}/commits/${sha}/pulls" --jq '.[0] // empty | {url: .html_url, number: .number, title: .title}' 2>/dev/null || true)"
  if [ -n "$pr_json" ]; then
    pr_url="$(jq -r '.url // empty' <<<"$pr_json")"
    pr_num="$(jq -r '.number // empty' <<<"$pr_json")"
    pr_title="$(jq -r '.title // empty' <<<"$pr_json")"
  fi
fi

if [ "${STATUS:-}" = "success" ]; then
  emoji="✅"; word="${OK_WORD:-passed}"; color=3066993
else
  emoji="❌"; word="FAILED"; color=15158332
fi

detail="$( [ -f "${DETAIL_FILE:-}" ] && tail -n 25 "$DETAIL_FILE" | cut -c1-200 | tail -c 1500 || echo "(no output captured)" )"

if [ -n "$pr_url" ]; then change="[#${pr_num} ${pr_title}](${pr_url})"; else change="\`${commit_subject}\`"; fi

payload="$(jq -n \
  --arg title "${emoji} ${SUBJECT:-CI} ${word}" \
  --arg desc "$(printf '```\n%s\n```' "$detail")" \
  --arg change "$change" \
  --arg actor "$actor" \
  --arg sha "${sha:0:7}" \
  --arg run "[View run](${run_url})" \
  --arg branch "${BRANCH:-}" \
  --arg xname "${EXTRA_NAME:-}" --arg xvalue "${EXTRA_VALUE:-}" \
  --arg url "$run_url" \
  --argjson color "$color" \
  --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{username: "kubernetes-event-exporter CI", embeds: [{
     title: $title, url: $url, color: $color, description: $desc, timestamp: $ts,
     fields: ([
       {name: "📦 Change", value: $change, inline: false},
       {name: "👤 By", value: $actor, inline: true},
       {name: "🔖 Commit", value: ("`" + $sha + "`"), inline: true},
       {name: "🔗 Actions", value: $run, inline: true}
     ]
     + (if $branch != "" then [{name: "🌿 Branch", value: ("`" + $branch + "`"), inline: true}] else [] end)
     + (if $xname != "" then [{name: $xname, value: $xvalue, inline: false}] else [] end)),
     footer: {text: "nerajchand/kubernetes-event-exporter"}
  }]}')"

if [ -n "${DRY_RUN:-}" ]; then echo "$payload"; exit 0; fi

curl -sS --fail -H "Content-Type: application/json" -d "$payload" "$DISCORD_WEBHOOK_URL" \
  || echo "::warning::Discord notification failed to send"
exit 0
