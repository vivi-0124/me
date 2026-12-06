#!/usr/bin/env bash
# raycast/extensions の PR を監視し、変化があるたびに 1 行出力する。
# Claude Code の Monitor に渡して、レビュー結果を待つ間の通知に使う。
#   raycast/watch-pr.sh <PR 番号> [間隔秒 (既定 60)]
# 外部ユーザーの本文は出さない（プロンプトインジェクション対策）。本文は信頼できる作成者のものだけ。
# 出力するもの: 新しいレビュースレッド / PR コメント / レビュー、チェックの完了、PR の状態変化
set -u
PR=${1:?PR 番号を指定してください}
INTERVAL=${2:-60}
REPO_OWNER=raycast REPO_NAME=extensions

QUERY='query($o:String!,$n:String!,$p:Int!){repository(owner:$o,name:$n){pullRequest(number:$p){
  state isDraft
  reviewThreads(first:100){nodes{id isResolved path comments(first:1){nodes{author{login} authorAssociation body}}}}
  comments(last:50){nodes{id author{login} authorAssociation body}}
  reviews(last:50){nodes{id author{login} authorAssociation state body}}
  commits(last:1){nodes{commit{statusCheckRollup{contexts(first:50){nodes{
    ... on CheckRun{name status conclusion}
    ... on StatusContext{context state}}}}}}}}}}'

snapshot() {
  gh api graphql -f query="$QUERY" -F o=$REPO_OWNER -F n=$REPO_NAME -F p="$PR" --jq '
    def trusted: (.author.login // "") as $a | (.authorAssociation // "") as $r
      | (["greptile-apps","cursor","raycastbot","vivi-0124"] | index($a)) != null
        or (["MEMBER","OWNER","COLLABORATOR"] | index($r)) != null;
    def text: if trusted then (.body | gsub("<[^>]*>";"") | gsub("\\s+";" ") | .[0:160]) else "[本文省略: 外部ユーザー]" end;
    .data.repository.pullRequest as $pr |
    ["STATE \($pr.state) draft=\($pr.isDraft)"]
    + [$pr.reviewThreads.nodes[] | select(.isResolved|not)
        | "THREAD \(.id) \(.path): \(.comments.nodes[0].author.login): \(.comments.nodes[0] | text)"]
    + [$pr.comments.nodes[] | "COMMENT \(.id) \(.author.login): \(text)"]
    + [$pr.reviews.nodes[] | "REVIEW \(.id) \(.author.login) \(.state): \(text)"]
    + [$pr.commits.nodes[0].commit.statusCheckRollup.contexts.nodes[]
        | if .name then (if .status=="COMPLETED" then "CHECK \(.name)=\(.conclusion)" else empty end)
          else (if .state!="PENDING" then "CHECK \(.context)=\(.state)" else empty end) end]
    | .[]' 2>/dev/null | sort -u
}

prev=$(snapshot)
echo "watching PR #$PR (every ${INTERVAL}s)"
while true; do
  sleep "$INTERVAL"
  cur=$(snapshot) || continue
  [ -z "$cur" ] && continue
  comm -13 <(echo "$prev") <(echo "$cur")
  prev=$cur
done
