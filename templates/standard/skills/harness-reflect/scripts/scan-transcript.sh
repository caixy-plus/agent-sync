#!/usr/bin/env bash
# Pure POSIX awk scanner and A/B comparator for AGY/JSONL session transcripts.
# Zero Python, jq, or Node.js dependencies.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  scan-transcript.sh <transcript.jsonl>
  scan-transcript.sh --compare <baseline.jsonl> <candidate.jsonl>

Modes:
  Single file : Summarizes step count, tool call frequencies, error count,
                consecutive error clusters (>=2), longest no-edit exploration
                stretch, and user input/correction previews (redacted).
  --compare   : Side-by-side Markdown diff table of key trajectory metrics for
                Propose-Probe-Compose evaluation.
EOF
}

scan_metrics_tsv() {
  local f="$1"
  local detail_out="${2:-/dev/null}"
  awk -v detail_out="$detail_out" '
    function redact(s) {
      gsub(/AKIA[0-9A-Z]{16}/, "<REDACTED>", s)
      gsub(/(ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}/, "<REDACTED>", s)
      gsub(/github_pat_[A-Za-z0-9_]{20,}/, "<REDACTED>", s)
      gsub(/sk-[A-Za-z0-9]{20,}/, "<REDACTED>", s)
      gsub(/Bearer [A-Za-z0-9._-]{16,}/, "Bearer <REDACTED>", s)
      return s
    }
    function unescape_preview(s) {
      gsub(/\\n/, " ", s)
      gsub(/\\t/, " ", s)
      gsub(/\\"/, "\"", s)
      gsub(/[[:space:]]+/, " ", s)
      s = redact(s)
      if (length(s) > 140) s = substr(s, 1, 137) "..."
      return s
    }
    function is_edit_tool(t) {
      tl = tolower(t)
      return (tl ~ /^(write_file|edit_file|replace_file_content|multi_replace_file_content|write_to_file|write|edit|multiedit|apply_patch|patch)$/)
    }
    BEGIN {
      steps = 0; total_tools = 0; err_steps = 0; edit_calls = 0
      cur_err_streak = 0; err_clusters = 0; cluster_start = 0
      no_edit_streak = 0; max_no_edit = 0
      user_turns = 0
    }
    /^[[:space:]]*$/ { next }
    {
      steps++
      line = $0
      step_idx = steps - 1
      if (match(line, /"step_index"[[:space:]]*:[[:space:]]*[0-9]+/)) {
        si = substr(line, RSTART, RLENGTH)
        sub(/^[^:]+:[[:space:]]*/, "", si)
        step_idx = si + 0
      }

      stype = ""
      if (match(line, /"type"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
        stype = substr(line, RSTART, RLENGTH)
        sub(/^[^:]+:[[:space:]]*"/, "", stype); sub(/"$/, "", stype)
      }
      status = ""
      if (match(line, /"status"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
        status = substr(line, RSTART, RLENGTH)
        sub(/^[^:]+:[[:space:]]*"/, "", status); sub(/"$/, "", status)
      }

      has_edit_here = 0
      # Extract tool_calls":[{"name":"..."}] or standalone "tool":"..." / "toolName":"..."
      rest = line
      while (match(rest, /"name"[[:space:]]*:[[:space:]]*"[A-Za-z0-9_.:-]+"/)) {
        seg = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
        tname = seg
        sub(/^[^:]+:[[:space:]]*"/, "", tname); sub(/"$/, "", tname)
        total_tools++
        tool_cnt[tname]++
        if (is_edit_tool(tname)) {
          edit_calls++
          has_edit_here = 1
        }
      }
      if (match(line, /"(tool|toolName|tool_name)"[[:space:]]*:[[:space:]]*"[A-Za-z0-9_.:-]+"/)) {
        seg = substr(line, RSTART, RLENGTH)
        tname = seg
        sub(/^[^:]+:[[:space:]]*"/, "", tname); sub(/"$/, "", tname)
        total_tools++
        tool_cnt[tname]++
        if (is_edit_tool(tname)) {
          edit_calls++
          has_edit_here = 1
        }
      }

      if (has_edit_here) {
        no_edit_streak = 0
      } else {
        no_edit_streak++
        if (no_edit_streak > max_no_edit) max_no_edit = no_edit_streak
      }

      is_err = 0
      if (toupper(status) == "ERROR" || line ~ /"is_error"[[:space:]]*:[[:space:]]*true/) is_err = 1
      else if (line ~ /"error"[[:space:]]*:[[:space:]]*"[^"]+/) is_err = 1
      else if (line ~ /Command exited with code [1-9][0-9]*/) is_err = 1

      if (is_err) {
        err_steps++
        if (cur_err_streak == 0) cluster_start = step_idx
        cur_err_streak++
        if (detail_out != "/dev/null") {
          err_lines[++n_err_lines] = sprintf("- Step %d: `%s`", step_idx, unescape_preview(line))
        }
      } else {
        if (cur_err_streak >= 2) {
          err_clusters++
          if (detail_out != "/dev/null") {
            cluster_notes[++n_clusters] = sprintf("- Steps %d..%d (%d consecutive error steps)", cluster_start, step_idx - 1, cur_err_streak)
          }
        }
        cur_err_streak = 0
      }

      if (stype == "USER_INPUT" || line ~ /"role"[[:space:]]*:[[:space:]]*"user"/) {
        user_turns++
        if (detail_out != "/dev/null") {
          prev = ""
          if (match(line, /"content"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"/)) {
            prev = substr(line, RSTART, RLENGTH)
            sub(/^[^:]+:[[:space:]]*"/, "", prev); sub(/"$/, "", prev)
          }
          user_notes[++n_user] = sprintf("- Step %d (user #%d): %s", step_idx, user_turns, unescape_preview(prev))
        }
      }
    }
    END {
      if (cur_err_streak >= 2) {
        err_clusters++
        if (detail_out != "/dev/null") {
          cluster_notes[++n_clusters] = sprintf("- Steps %d..%d (%d consecutive error steps)", cluster_start, steps - 1, cur_err_streak)
        }
      }
      printf "%d\t%d\t%d\t%d\t%d\t%d\t%d\n", steps, total_tools, err_steps, err_clusters, edit_calls, max_no_edit, user_turns
      if (detail_out != "/dev/null") {
        print "### Tool Call Frequency" > detail_out
        if (total_tools == 0) {
          print "- (none recorded)" > detail_out
        } else {
          for (t in tool_cnt) printf "- `%s`: %d\n", t, tool_cnt[t] > detail_out
        }
        print "" > detail_out
        print "### Consecutive Error Clusters (>=2)" > detail_out
        if (n_clusters == 0) {
          print "- (none)" > detail_out
        } else {
          for (i = 1; i <= n_clusters; i++) print cluster_notes[i] > detail_out
        }
        if (n_err_lines > 0) {
          print "" > detail_out
          print "### Error Step Previews (Redacted)" > detail_out
          cap = (n_err_lines > 15 ? 15 : n_err_lines)
          for (i = 1; i <= cap; i++) print err_lines[i] > detail_out
          if (n_err_lines > cap) printf "- ... (%d more error steps)\n", n_err_lines - cap > detail_out
        }
        print "" > detail_out
        print "### User Turns / Potential Corrections" > detail_out
        if (n_user == 0) {
          print "- (none)" > detail_out
        } else {
          cap = (n_user > 15 ? 15 : n_user)
          for (i = 1; i <= cap; i++) print user_notes[i] > detail_out
        }
        close(detail_out)
      }
    }
  ' "$f"
}

if [ $# -eq 0 ]; then
  usage >&2
  exit 1
fi

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
  --compare)
    [ $# -eq 3 ] || { echo "ERROR: --compare requires <baseline.jsonl> <candidate.jsonl>" >&2; exit 1; }
    BASE_F="$2"
    CAND_F="$3"
    [ -f "$BASE_F" ] || { echo "ERROR: file not found: $BASE_F" >&2; exit 1; }
    [ -f "$CAND_F" ] || { echo "ERROR: file not found: $CAND_F" >&2; exit 1; }
    base_m="$(scan_metrics_tsv "$BASE_F")"
    cand_m="$(scan_metrics_tsv "$CAND_F")"
    awk -v b="$base_m" -v c="$cand_m" -v bf="$BASE_F" -v cf="$CAND_F" '
      BEGIN {
        split(b, bm, "\t"); split(c, cm, "\t")
        names[1] = "Total Steps"; names[2] = "Tool Calls"; names[3] = "Error Steps"
        names[4] = "Consecutive Error Clusters"; names[5] = "Edit Tool Calls"
        names[6] = "Max No-Edit Stretch"; names[7] = "User Turns"
        printf "## Transcript A/B Comparison\n"
        printf "- **Baseline**: `%s`\n- **Candidate**: `%s`\n\n", bf, cf
        print "| Metric | Baseline | Candidate | Delta |"
        print "|---|---:|---:|---:|"
        for (i = 1; i <= 7; i++) {
          d = cm[i] - bm[i]
          printf "| %s | %d | %d | %+d |\n", names[i], bm[i], cm[i], d
        }
      }
    '
    exit 0
    ;;
esac

TRANSCRIPT="$1"
[ -f "$TRANSCRIPT" ] || { echo "ERROR: transcript file not found: $TRANSCRIPT" >&2; exit 1; }

TMP_DETAIL="$(mktemp "${TMPDIR:-/tmp}/scan-transcript.XXXXXX")"
trap 'rm -f "$TMP_DETAIL"' EXIT

METRICS="$(scan_metrics_tsv "$TRANSCRIPT" "$TMP_DETAIL")"
IFS=$'\t' read -r STEPS TOOLS ERRS CLUSTERS EDITS MAX_NOEDIT USERS <<< "$METRICS"

echo "## Transcript Trajectory Scan"
echo "- **File**: \`$TRANSCRIPT\`"
echo "- **Steps**: $STEPS | **Tool Calls**: $TOOLS | **Error Steps**: $ERRS | **Error Clusters (>=2)**: $CLUSTERS"
echo "- **Edit Calls**: $EDITS | **Longest No-Edit Stretch**: $MAX_NOEDIT steps | **User Turns**: $USERS"
echo ""
cat "$TMP_DETAIL"
exit 0
