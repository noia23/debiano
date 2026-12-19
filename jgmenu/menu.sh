#!/usr/bin/env bash
set -euo pipefail

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

jgmenu_run lx > "$tmp"

awk -F',' '
function trim(s) {
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
  return s
}
function extract_tag(s,    t) {
  t = s
  sub(/.*\^tag\(/, "", t)
  sub(/\).*/, "", t)
  sub(/,.*$/, "", t)
  return trim(t)
}
function extract_checkout(s,    t) {
  t = s
  sub(/.*\^checkout\(/, "", t)
  sub(/\).*/, "", t)
  sub(/,.*$/, "", t)
  return trim(t)
}
{
  raw[NR] = $0
  total = NR

  if ($0 ~ /\^tag\(/) {
    cur_tag = extract_tag($0)
    if (!(cur_tag in seen_tag)) {
      seen_tag[cur_tag] = 1
      tag_order[++tag_count] = cur_tag
      tag_header[cur_tag] = $0
    }
    next
  }

  if (cur_tag == "") {
    root_lines[++root_count] = $0
    next
  }

  if ($0 ~ /^[[:space:]]*$/ || $0 ~ /^!sep/ || $0 ~ /^#/) {
    next
  }

  name = trim($1)
  cmd = trim($2)
  sub(/[[:space:]]+%.*/, "", cmd)
  if (cmd == "") next

  # Mantém 1ª ocorrência global por nome|comando (ajuste se quiser por categoria)
  key = tolower(name) "|" tolower(cmd)
  if (!(seen_item[key]++)) {
    c = ++item_count[cur_tag]
    items[cur_tag, c] = $0
  }
}
END {
  # Fallback de segurança: se não detectou tags, devolve o lx original
  if (tag_count == 0) {
    for (i = 1; i <= total; i++) print raw[i]
    exit
  }

  for (i = 1; i <= root_count; i++) {
    l = root_lines[i]
    if (l ~ /\^checkout\(/) {
      target = extract_checkout(l)
      if ((item_count[target] + 0) == 0) continue
    }
    print l
  }

  for (t = 1; t <= tag_count; t++) {
    tag = tag_order[t]
    if ((item_count[tag] + 0) > 0) {
      print ""
      print tag_header[tag]
      for (j = 1; j <= item_count[tag]; j++) print items[tag, j]
    }
  }
}
' "$tmp"
