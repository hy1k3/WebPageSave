#!/bin/zsh

set -euo pipefail

manifest_path="${1:-./test-webpages.tsv}"
output_root="${2:-./saved-pages}"
script_dir="${0:A:h}"
save_script="$script_dir/save-webpage.swift"
binary_path="/tmp/webpagesave-batch"
module_cache="/tmp/webpagesave-batch-module-cache"

if [[ ! -f "$manifest_path" ]]; then
  print -u2 -- "Manifest niet gevonden: $manifest_path"
  exit 1
fi

if [[ ! -f "$save_script" ]]; then
  print -u2 -- "Script niet gevonden: $save_script"
  exit 1
fi

manifest_dir="${manifest_path:A:h}"
manifest_abs="${manifest_path:A}"
output_root_abs="${output_root:A}"

mkdir -p "$output_root_abs" "$module_cache"
swiftc -module-cache-path "$module_cache" "$save_script" -o "$binary_path"

normalize_source() {
  local raw_source="$1"

  case "$raw_source" in
    http://*|https://*|file://*)
      print -r -- "$raw_source"
      ;;
    *)
      print -r -- "${manifest_dir}/${raw_source}"
      ;;
  esac
}

print -- "Manifest: $manifest_abs"
print -- "Uitvoer:  $output_root_abs"

while IFS=$'\t' read -r slug source format sidecars wait width; do
  if [[ -z "${slug:-}" || "$slug" == \#* ]]; then
    continue
  fi

  if [[ -z "${source:-}" || -z "${format:-}" ]]; then
    print -u2 -- "Ongeldige regel in manifest voor slug '$slug'"
    exit 1
  fi

  page_dir="$output_root_abs/$slug"
  source_abs="$(normalize_source "$source")"
  mkdir -p "$page_dir"

  cat > "$page_dir/source.txt" <<EOF
slug: $slug
source: $source_abs
format: $format
sidecars: ${sidecars:--}
wait: ${wait:-2}
width: ${width:-1280}
EOF

  cmd=(
    "$binary_path"
    "$source_abs"
    "--format" "$format"
    "--output" "$page_dir/page.$format"
  )

  if [[ -n "${wait:-}" && "$wait" != "-" ]]; then
    cmd+=("--wait" "$wait")
  fi

  if [[ -n "${width:-}" && "$width" != "-" ]]; then
    cmd+=("--width" "$width")
  fi

  if [[ -n "${sidecars:-}" && "$sidecars" != "-" ]]; then
    for entry in ${(s:,:)sidecars}; do
      case "$entry" in
        pdf)
          cmd+=("--also-pdf")
          ;;
        txt)
          cmd+=("--txt")
          ;;
        png)
          cmd+=("--png")
          ;;
        "")
          ;;
        *)
          print -u2 -- "Onbekende sidecar: $entry"
          exit 1
          ;;
      esac
    done
  fi

  print -- ""
  print -- "[$slug]"
  print -- "source: $source_abs"
  "${cmd[@]}"
done < "$manifest_abs"

print -- ""
print -- "Klaar. Elke pagina heeft een eigen map onder $output_root_abs"
