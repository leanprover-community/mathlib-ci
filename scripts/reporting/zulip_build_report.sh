#!/bin/bash

# Summarise the messages in a `lake build` log as a Zulip message.
#
# Usage: zulip_build_report.sh <lake build output file>
#
# The Zulip message is written to stdout in the `GITHUB_OUTPUT` format, as the `zulip-message`
# output; if `GITHUB_STEP_SUMMARY` is set, a full report listing every message with all of its
# locations is written there as well.
#
# Environment variables:
# * `TARGET_REPO`/`TARGET_SHA` (default: `REPO`/`SHA`, then `GITHUB_REPOSITORY`/`GITHUB_SHA`):
#   the repository and commit that was built; the location links point here.
# * `WORKFLOW_REPO`/`WORKFLOW_RUN_ID` (default: as above): the workflow run to link to.
# * `WORKFLOW` (default: `GITHUB_WORKFLOW`): the workflow name used in the message header.
# * `SUCCESS`: `true` if the build succeeded.
# * `DESCRIPTION`: an optional line of Markdown, printed after the header, explaining what was run.
# * `INFO`: set to `true` to also report info messages (panics are always reported).
# * `LOCATIONS_MAX_COUNT` (default `0`): in the Zulip message, messages occurring at most this
#   many times list their locations, linked to the source. `0` disables the location column.
# * `MAX_ROWS` (default `0`): the maximum number of rows per table in the Zulip message;
#   `0` means no limit. Zulip messages are limited to 10000 characters.
# * `BY_LINTER`: set to `true` to break the warning and info counts down by linter, and to report
#   docstring warnings separately, by file.
# * `LOCATIONS`: set to `true` to list every message with its location in the Zulip message, instead
#   of counting identical messages. This replaces `LOCATIONS_MAX_COUNT` and `MAX_ROWS`: rows are
#   dropped only when the message would exceed `MAX_MESSAGE_LENGTH`.
# * `MAX_MESSAGE_LENGTH` (default `10000`): the length limit used with `LOCATIONS`.

lean_outfile=$1
target_repo=${TARGET_REPO:-${REPO:-${GITHUB_REPOSITORY}}}
target_sha=${TARGET_SHA:-${SHA:-${GITHUB_SHA}}}
workflow_repo=${WORKFLOW_REPO:-${REPO:-${GITHUB_REPOSITORY}}}
workflow_run_id=${WORKFLOW_RUN_ID:-${RUN_ID:-${GITHUB_RUN_ID}}}
workflow_name=${WORKFLOW:-${GITHUB_WORKFLOW}}
info=${INFO:-false}
description=${DESCRIPTION:-}
locations_max_count=${LOCATIONS_MAX_COUNT:-0}
max_rows=${MAX_ROWS:-0}
by_linter=${BY_LINTER:-false}
locations=${LOCATIONS:-false}
max_message_length=${MAX_MESSAGE_LENGTH:-10000}

run_url="https://github.com/${workflow_repo}/actions/runs/${workflow_run_id}"
blob_url="https://github.com/${target_repo}/blob/${target_sha}/"

# Skip the lines about build progress.
filtered_out=$(grep -v '^✔' "${lean_outfile}" | grep -v '^trace: ')
echo "$(wc -l <<<"${filtered_out}") lines of output" >&2

if [ "${by_linter}" == "true" ]; then
  # Tag the first line of each warning and info message with its linter, or "other",
  # read from Lean's closing "This linter can be disabled with `set_option linter.foo false`".
  tagged=$(awk '
    function flush() { if (msg != "") print linter "\t" msg; msg = "" }
    /^(error|warning|info): / { flush(); if ($0 !~ /^error: |PANIC at /) msg = $0; linter = "other" }
    sub(/.*This linter can be disabled with `set_option linter\./, "") { linter = $1 }
    END { flush() }' <<<"${filtered_out}")
  # Docstring syntax warnings are numerous and rarely urgent, so take them out of the other counts.
  docstring_lines=$(sed -n 's/^style\.docStringVerso\t\(warning: \)/\1/p' <<<"${tagged}")
  # No trailing newline: with no docstring warnings, an empty pattern would remove every blank line.
  filtered_out=$(grep -vxFf <(printf '%s' "${docstring_lines}") <<<"${filtered_out}")
  docstring_files=$(sed 's/^warning: \(\.\/\)*\([^:]*\):.*/\2/' <<<"${docstring_lines}" | sort | uniq -c | sort -bgr)
  # Sub-bullets counting the remaining messages of severity $1 per linter.
  # shellcheck disable=SC2016 # The backticks are Markdown.
  linter_counts() {
    sed -n "s/^\([^\t]*\)\t$1: .*/\1/p" <<<"${tagged}" | grep -vx 'style\.docStringVerso' |
      sort | uniq -c | sort -bgr | sed 's/^ *\([0-9]*\) \(.*\)$/  * `\2`: \1/'
  }
  warning_linters=$(linter_counts warning)
  info_linters=$(linter_counts info)
fi

# Categorize the output.
counts=()
# Panics are reported as an info message.
# They should be very prominent when debugging, so treat them differently.
if panic_lines=$(grep '^info: .*PANIC at ' <<<"${filtered_out}"); then
  counts+=( "$(printf 'Panics: %d' "$(wc -l <<<"${panic_lines}")")" )
  echo "$(wc -l <<<"${panic_lines}") lines of panic" >&2
fi
if error_lines=$(grep '^error: ' <<<"${filtered_out}"); then
  counts+=( "$(printf 'Errors: %d' "$(wc -l <<<"${error_lines}")")" )
  echo "$(wc -l <<<"${error_lines}") lines of errors" >&2
fi
if [ -n "${docstring_lines}" ]; then
  counts+=( "Docstring warnings: $(wc -l <<<"${docstring_lines}") in $(wc -l <<<"${docstring_files}") files" )
fi
if warning_lines=$(grep '^warning: ' <<<"${filtered_out}"); then
  warning_count="$(printf 'Warnings: %d' "$(wc -l <<<"${warning_lines}")")${warning_linters:+$'\n'${warning_linters}}"
  if [ "${locations}" != "true" ]; then
    counts+=( "${warning_count}" )
  fi
  echo "$(wc -l <<<"${warning_lines}") lines of warnings" >&2
fi
if info_lines=$(grep '^info: ' <<<"${filtered_out}" | grep -v 'PANIC at '); then
  counts+=( "$(printf 'Info messages: %d' "$(wc -l <<<"${info_lines}")")${info_linters:+$'\n'${info_linters}}" )
  echo "$(wc -l <<<"${info_lines}") lines of info" >&2
fi
# With locations, the warnings table comes last (see below), so list its count last too.
if [ -n "${warning_count}" ] && [ "${locations}" == "true" ]; then
  counts+=( "${warning_count}" )
fi

# Print a Markdown table of the message lines in $1 (`severity: file:line:col: message`) under
# the column heading $2, one row per distinct message, most frequent first.
# Messages occurring at most $3 times list their locations; $4 caps the rows (0 = no limit).
table() {
  local lines=$1 heading=$2 loc_max=$3 max_rows=$4 rows total
  # shellcheck disable=SC2001 # The sed version is (hours!) faster than native Bash string manipulation.
  rows=$(sed -E 's/^[a-z]*: ([^:]*):([0-9]+):[0-9]+: (.*)$/\3\t\1:\2/' <<<"${lines}" |
    sort -t $'\t' -k1,1 |
    awk -F '\t' -v loc_max="${loc_max}" -v base="${blob_url}" '
      # The input is sorted by message, so equal messages are contiguous.
      function flush() { if (n) printf "%7d\t%s\t%s\n", n, msg, (n <= loc_max ? locs : "") }
      $1 != msg || NR == 1 { flush(); msg = $1; n = 0; locs = "" }
      {
        n++
        if (n <= loc_max && $2 != "") {
          split($2, pos, ":")
          locs = locs (locs == "" ? "" : ", ") "[" $2 "](" base pos[1] "#L" pos[2] ")"
        }
      }
      END { flush() }' |
    sort -t $'\t' -k1,1nr -k2,2r)
  total=$(wc -l <<<"${rows}")
  if (( max_rows > 0 && total > max_rows )); then
    rows=$(head -n "${max_rows}" <<<"${rows}")
    rows+=$'\n\t'"… and $(( total - max_rows )) more distinct messages: see the [full report](${run_url})"
  fi
  if (( loc_max > 0 )); then
    printf '| | %s | Location |\n| ---: | --- | --- |\n' "${heading}"
    awk -F '\t' '{ printf "| %s | %s | %s |\n", $1, $2, $3 }' <<<"${rows}"
  else
    printf '| | %s |\n| ---: | --- |\n' "${heading}"
    awk -F '\t' '{ printf "| %s | %s |\n", $1, $2 }' <<<"${rows}"
  fi
}

# With locations, the tables can outgrow a Zulip message, and Zulip would cut it off mid-table.
# Instead, drop the table rows that do not fit and say how many there were.
fit_message() {
  if [ "${locations}" != "true" ]; then cat; return; fi
  LC_ALL=C awk -v max="${max_message_length}" -v run="${run_url}" '
    # Keep room for what is printed after the cut. Bytes are at least as many as characters.
    BEGIN { max -= 200 + 2 * length(run) }
    !cut && used + length($0) + 1 <= max {
      print; used += length($0) + 1
      if ($0 ~ /^```spoiler /) { open = 1; table = 0 }
      else if ($0 == "```") open = 0
      else if ($0 ~ /^\| -/) table = 1
      next
    }
    { cut = 1 }
    # Finish the table header, so that the table stays valid.
    open && !table { print; table = /^\| -/; next }
    open && /^\| / { rows++; next }
    open && $0 == "```" {
      if (rows) print "| … | " rows " more; see the [workflow run](" run ") |"
      print; open = 0; next
    }
    NF { lost = 1 }
    END { if (lost) print "\nSome messages were left out to fit the Zulip message size limit; see the [workflow run](" run ")." }'
}

# Print the messages whose first lines are $2 as a table of locations and messages, sorted by location,
# in a spoiler titled $1. Indented lines after a first line continue its message.
occurrences() {
  echo "\`\`\`spoiler $1 ($(wc -l <<<"$2"))"
  echo "| Location | Message |"
  echo "| --- | --- |"
  awk 'NR == FNR { want[$0]; next }
    function flush() { if (msg != "") print msg; msg = "" }
    $0 in want { flush(); msg = $0; sub(/^[a-z]+: (\.\/)*/, "", msg); next }
    msg != "" && /^ / { sub(/^ +/, " "); msg = msg $0; next }
    { flush() }
    END { flush() }' <(printf '%s\n' "$2") <(printf '%s\n' "${filtered_out}") |
    LC_ALL=C sort -t : -k1,1 -k2,2n -k3,3n |
    awk '
      # Escape `|` outside code spans, where it would end the table cell. After an unmatched backtick, it is not code.
      function cell(s,    n, part, i, out) {
        n = split(s, part, "`")
        for (i = 1; i <= n; i++) { if (i % 2 || i == n) gsub(/\|/, "\\|", part[i]); out = out (i > 1 ? "`" : "") part[i] }
        return out
      }
      /^[^:]*:[0-9]+:[0-9]+: / { i = index($0, ": "); print "| `" substr($0, 1, i - 1) "` | " cell(substr($0, i + 2)) " |"; next }
      { print "| | " cell($0) " |" }'
  echo "\`\`\`"
  echo
}

# Print the ten files with the most docstring warnings.
docstring_table() {
  echo "\`\`\`spoiler Docstring warnings by file"
  echo "| | File |"
  echo "| ---: | --- |"
  awk -v run="${run_url}" '
    NR <= 10 { print "| " $1 " | `" $2 "` |" }
    END { if (NR > 10) print "| … | " NR - 10 " more files; see the [workflow run](" run ") |" }' <<<"${docstring_files}"
  echo "\`\`\`"
  echo
}

if [ "true" == "${SUCCESS}" ]; then
  icon="✅"
  ended="succeeded"
else
  icon="❌"
  ended="failed"
fi

# Write the report, with locations for messages occurring at most $1 times and at most $2 rows
# per table. If $3 is `true`, this is the full report, which `LOCATIONS` does not affect and which
# lists the docstring warnings like all other messages.
report() {
  local loc_max=$1 max_rows=$2 full=${3:-false}
  local header="${icon} ${workflow_name} run on [${target_repo}](https://github.com/${target_repo}) (commit [${target_sha}](https://github.com/${target_repo}/commit/${target_sha}))"
  if (( ${#counts[@]} == 0 )); then
    echo "${header} [${ended} without messages](${run_url})."
    [ -z "${description}" ] || printf '%s\n' "${description}"
  else
    echo "${header} [${ended} with messages](${run_url}):"
    [ -z "${description}" ] || printf '%s\n' "${description}"
    printf '\n* %s' "${counts[@]}"
    printf '\n\n'
  fi

  # $1: message lines, $2: spoiler title, $3: column heading
  section() {
    [ -n "$1" ] || return 0
    echo "\`\`\`spoiler $2"
    table "$1" "$3" "${loc_max}" "${max_rows}"
    echo "\`\`\`"
    echo
  }
  if [ "${locations}" == "true" ] && [ "${full}" != "true" ]; then
    [ -z "${panic_lines}" ] || occurrences "Panics" "${panic_lines}"
    [ -z "${error_lines}" ] || occurrences "Errors" "${error_lines}"
    [ -z "${docstring_lines}" ] || docstring_table
    [ -z "${info_lines}" ] || [ "${info}" == "false" ] || occurrences "Info messages" "${info_lines}"
    # The warnings come last: they are usually the largest table, so `fit_message` cuts them first.
    [ -z "${warning_lines}" ] || occurrences "Warnings" "${warning_lines}"
    return
  fi
  section "${panic_lines}" "Panic counts" "Panic description"
  section "${error_lines}" "Error counts" "Error description"
  if [ "${full}" == "true" ]; then
    section "${docstring_lines}" "Docstring warning counts" "Docstring warning description"
  elif [ -n "${docstring_lines}" ]; then
    docstring_table
  fi
  section "${warning_lines}" "Warning counts" "Warning description"
  [ "${info}" == "false" ] || section "${info_lines}" "Info message counts" "Info message"
}

delimiter=$(cat /proc/sys/kernel/random/uuid)
echo "zulip-message<<${delimiter}"
report "${locations_max_count}" "${max_rows}" | fit_message
echo "${delimiter}"

if [ -n "${GITHUB_STEP_SUMMARY}" ]; then
  # The `spoiler` blocks are Zulip syntax; GitHub renders `<details>` instead.
  # shellcheck disable=SC2016 # The backticks are literal Markdown.
  report 1000000000 0 true |
    sed -E 's/^```spoiler (.*)$/<details><summary>\1<\/summary>\n/; s/^```$/\n<\/details>/' \
    >> "${GITHUB_STEP_SUMMARY}"
fi
