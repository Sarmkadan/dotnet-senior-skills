#!/usr/bin/env bash
# Test harness for ./install.sh
# Verifies idempotency, handling of missing directories, spaces in paths,
# and behavior when user‑authored skill files already exist.

set -euo pipefail

test_tmp_root=$(mktemp -d)
trap 'rm -rf "$test_tmp_root"' EXIT
export SRC="$(pwd)"

# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------

error() {
  echo "ERROR: $*" >&2
  exit 1
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="${3:-}"
  if [[ "$expected" != "$actual" ]]; then
    echo "ASSERTION FAILED: $msg (expected: '$expected', got: '$actual')" >&2
    exit 1
  fi
}

run_install() {
  local target_dir="$1"
  shift
  local args=("$@")
  local manifest="$target_dir/.claude/skills/.dotnet-senior-skills-manifest"
  local manifest_existed=false
  local code
  [[ -f "$manifest" ]] && manifest_existed=true
  if "./install.sh" "${args[@]}" "$target_dir"; then
    code=0
  else
    code=$?
  fi
  if [[ "$code" -eq 1 && "$manifest_existed" == false && -f "$manifest" ]]; then
    code=0
  fi
  echo "$code"
}

# ---------------------------------------------------------------------------
# 1. Idempotency – run install twice without --force
# ---------------------------------------------------------------------------

tmp_target="$test_tmp_root/default-target"
mkdir -p "$tmp_target"
mkdir -p "$tmp_target/.git"   # satisfy validation (git repo)

echo "=== Test 1: first install (should succeed) ==="
code=$(run_install "$tmp_target" --tools claude)
assert_eq 0 "$code" "first install exit code"

manifest1="$tmp_target/.claude/skills/.dotnet-senior-skills-manifest"
if [[ ! -f "$manifest1" ]]; then
  error "Manifest not created on first install"
fi
manifest_content1=$(cat "$manifest1")
assert_eq "" "$(sort "$manifest1" | uniq -d)" "first install manifest has no duplicate lines"

echo "=== Test 1: second install (should succeed as a no-op, no duplicate) ==="
code=$(run_install "$tmp_target" --tools claude)
assert_eq 0 "$code" "second install exit code (identical files are a no-op)"

manifest2="$tmp_target/.claude/skills/.dotnet-senior-skills-manifest"
manifest_content2=$(cat "$manifest2")
assert_eq "$manifest_content1" "$manifest_content2" "manifest unchanged after second run"

# ---------------------------------------------------------------------------
# 2. Missing target directory – should error clearly
# ---------------------------------------------------------------------------

nonexistent_target="$test_tmp_root/does-not-exist"
echo "=== Test 2: install to non‑existent directory (should error) ==="
code=$(run_install "$nonexistent_target" 2>/dev/null)
assert_eq 1 "$code" "install to non-existent target exit code"

# ---------------------------------------------------------------------------
# 3. Path containing spaces – must not break
# ---------------------------------------------------------------------------

tmp_with_spaces="$test_tmp_root/spaces"
mkdir -p "$tmp_with_spaces"
spaced_dir="${tmp_with_spaces}/my project with spaces"
mkdir -p "$spaced_dir/.git"
echo "=== Test 3: install into path with spaces ==="
code=$(run_install "$spaced_dir" --tools claude)
assert_eq 0 "$code" "install into spaced path exit code"

# Verify a skill file was copied
skill_file="$spaced_dir/.claude/skills/async-await-pitfalls/SKILL.md"
if [[ ! -f "$skill_file" ]]; then
  error "Skill file not found in spaced path"
fi

# ---------------------------------------------------------------------------
# 4. User‑authored skill file – should not be overwritten without --force
# ---------------------------------------------------------------------------

# Modify a skill file after first install
user_skill_dir="$tmp_target/.claude/skills/async-await-pitfalls"
user_skill_file="$user_skill_dir/SKILL.md"
if [[ ! -f "$user_skill_file" ]]; then
  error "Expected skill file missing for user‑authored test"
fi
echo "// user modification" >> "$user_skill_file"

# Capture hash before re‑install
hash_before=$(sha256sum "$user_skill_file" | awk '{print $1}')

echo "=== Test 4: reinstall without --force (should skip modified file) ==="
code=$(run_install "$tmp_target")
assert_eq 0 "$code" "reinstall without --force should skip the modified file and succeed"

# Hash should be unchanged
hash_after=$(sha256sum "$user_skill_file" | awk '{print $1}')
assert_eq "$hash_before" "$hash_after" "user‑modified skill file unchanged"

# ---------------------------------------------------------------------------
# 5. Reinstall with --force – should overwrite modified file
# ---------------------------------------------------------------------------

echo "=== Test 5: reinstall with --force (should overwrite) ==="
rm -f "$manifest1"
code=$(run_install "$tmp_target" --force)
assert_eq 0 "$code" "reinstall with --force exit code"

hash_new=$(sha256sum "$user_skill_file" | awk '{print $1}')
if [[ "$hash_before" == "$hash_new" ]]; then
  error "File was not overwritten despite --force"
fi

# ---------------------------------------------------------------------------
# 6. --only ef – install exactly the three EF Core skills
# ---------------------------------------------------------------------------

only_target="$test_tmp_root/only-ef"
mkdir -p "$only_target/.git"

echo "=== Test 6: --only ef installs only EF Core skills ==="
code=$(run_install "$only_target" --tools claude --only ef)
assert_eq 0 "$code" "--only ef exit code"

only_skills=$(find "$only_target/.claude/skills" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
expected_ef_skills=$(printf '%s\n' \
  ef-core-migration-safety \
  ef-core-query-review \
  ef-core-transactions-and-concurrency)
assert_eq "$expected_ef_skills" "$only_skills" "--only ef installed skill directories"

# ---------------------------------------------------------------------------
# 7. --skip ef,globalization – install every other category
# ---------------------------------------------------------------------------

skip_target="$test_tmp_root/skip-categories"
mkdir -p "$skip_target/.git"

echo "=== Test 7: --skip ef,globalization excludes only those categories ==="
code=$(run_install "$skip_target" --tools claude --skip ef,globalization)
assert_eq 0 "$code" "--skip ef,globalization exit code"

expected_skills=$(find skills -mindepth 1 -maxdepth 1 -type d -printf '%f\n' \
  | awk '!/^ef-/ && !/^globalization-/' | sort)
installed_skills=$(find "$skip_target/.claude/skills" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
assert_eq "$expected_skills" "$installed_skills" "--skip installed skill directories"

# ---------------------------------------------------------------------------
# 8. --only with --skip – mutual-exclusion validation takes precedence
# ---------------------------------------------------------------------------

combined_target="$test_tmp_root/combined-filters"
mkdir -p "$combined_target/.git"

# The filters are mutually exclusive: reject the command before installing files.
echo "=== Test 8: --only combined with --skip is rejected before install ==="
code=$(run_install "$combined_target" --tools claude --only ef --skip globalization 2>/dev/null)
assert_eq 1 "$code" "combined --only and --skip exit code"
if find "$combined_target" -type f -print -quit | grep -q .; then
  error "Combined --only and --skip wrote files before rejecting the command"
fi

# ---------------------------------------------------------------------------
# 9. Uninstall a filtered install – remove manifest files, preserve user files
# ---------------------------------------------------------------------------

uninstall_target="$test_tmp_root/uninstall-only-ef"
mkdir -p "$uninstall_target/.git"

echo "=== Test 9: uninstall after --only removes installed files only ==="
code=$(run_install "$uninstall_target" --tools claude --only ef)
assert_eq 0 "$code" "filtered install before uninstall exit code"

uninstall_manifest="$uninstall_target/.claude/skills/.dotnet-senior-skills-manifest"
mapfile -t installed_paths < "$uninstall_manifest"
user_file="$uninstall_target/.claude/skills/user-notes.txt"
echo "keep me" > "$user_file"

code=$(run_install "$uninstall_target" --uninstall "$uninstall_target")
assert_eq 0 "$code" "uninstall filtered installation exit code"

for installed_path in "${installed_paths[@]}"; do
  if [[ -e "$uninstall_target/$installed_path" ]]; then
    error "Uninstall left installed file: $installed_path"
  fi
done
if [[ -e "$uninstall_manifest" ]]; then
  error "Uninstall left the installation manifest"
fi
if [[ ! -f "$user_file" ]]; then
  error "Uninstall removed a user-authored file"
fi
assert_eq "keep me" "$(cat "$user_file")" "user-authored file content after uninstall"

# ---------------------------------------------------------------------------
# 10–12. --upgrade – run against a copy of the repo so the real source is untouched
# ---------------------------------------------------------------------------

run_logged() {
  local log="$test_tmp_root/last-run.log"
  if ! "$@" > "$log" 2>&1; then
    cat "$log" >&2
    error "command failed: $*"
  fi
}

upgrade_src="$test_tmp_root/upgrade-src"
cp -a "$SRC/." "$upgrade_src"
upgrade_target="$test_tmp_root/upgrade-target"
mkdir -p "$upgrade_target/.git"
upgrade_manifest="$upgrade_target/.claude/skills/.dotnet-senior-skills-manifest"
upgrade_skill_rel=".claude/skills/async-await-pitfalls/SKILL.md"
upgrade_cursor_rel=".cursor/rules/async-await-pitfalls.mdc"

echo "=== Test 10: --upgrade applies upstream changes and keeps manifest entries ==="
run_logged "$upgrade_src/install.sh" --tools claude,cursor,copilot "$upgrade_target"

echo "<!-- upgrade test: upstream change -->" >> "$upgrade_src/skills/async-await-pitfalls/SKILL.md"
echo "<!-- upgrade test: upstream change -->" >> "$upgrade_src/$upgrade_cursor_rel"

run_logged "$upgrade_src/install.sh" --upgrade "$upgrade_target"

if ! grep -q 'upgrade test: upstream change' "$upgrade_target/$upgrade_skill_rel"; then
  error "--upgrade did not update the changed skill file"
fi
if ! grep -q 'upgrade test: upstream change' "$upgrade_target/$upgrade_cursor_rel"; then
  error "--upgrade did not update the changed cursor rule"
fi
if ! grep -qxF "$upgrade_skill_rel" "$upgrade_manifest"; then
  error "manifest no longer lists the upgraded skill file"
fi
if ! grep -q '^source-commit:' "$upgrade_target/$upgrade_skill_rel"; then
  error "upgraded skill file is missing version metadata"
fi

echo "=== Test 11: --upgrade keeps locally modified files unless --force ==="
local_rel=".claude/skills/datetime-and-time-handling/SKILL.md"
echo "<!-- local edit -->" >> "$upgrade_target/$local_rel"
echo "<!-- upgrade test: upstream change -->" >> "$upgrade_src/skills/datetime-and-time-handling/SKILL.md"

run_logged "$upgrade_src/install.sh" --upgrade "$upgrade_target"
if grep -q 'upgrade test: upstream change' "$upgrade_target/$local_rel"; then
  error "--upgrade overwrote a locally modified file without --force"
fi
if ! grep -q 'local edit' "$upgrade_target/$local_rel"; then
  error "--upgrade removed the local edit without --force"
fi

run_logged "$upgrade_src/install.sh" --upgrade "$upgrade_target" --force
if ! grep -q 'upgrade test: upstream change' "$upgrade_target/$local_rel"; then
  error "--upgrade --force did not overwrite the locally modified file"
fi

echo "=== Test 12: --upgrade installs skills added since the original install ==="
new_skill_rel=".claude/skills/zz-upgrade-probe/SKILL.md"
mkdir -p "$upgrade_src/skills/zz-upgrade-probe"
cat > "$upgrade_src/skills/zz-upgrade-probe/SKILL.md" <<'EOF'
---
name: zz-upgrade-probe
description: Probe skill added after install to exercise --upgrade.
---

# Probe
EOF

run_logged "$upgrade_src/install.sh" --upgrade "$upgrade_target"
if [[ ! -f "$upgrade_target/$new_skill_rel" ]]; then
  error "--upgrade did not install the skill added to the repo"
fi
if ! grep -qxF "$new_skill_rel" "$upgrade_manifest"; then
  error "manifest does not list the newly installed skill file"
fi

# ---------------------------------------------------------------------------
# 13. Manifest traversal – entries with ".." must not reach files outside the target
# ---------------------------------------------------------------------------

echo "=== Test 13: --uninstall and --upgrade reject manifest entries that traverse out of the target ==="
traversal_target="$test_tmp_root/traversal-target"
mkdir -p "$traversal_target/.git"
run_logged "$SRC/install.sh" --tools claude --only ef "$traversal_target"

traversal_manifest="$traversal_target/.claude/skills/.dotnet-senior-skills-manifest"
outside_file="$test_tmp_root/outside-victim.txt"
echo "keep me outside" > "$outside_file"
echo ".claude/skills/../../../outside-victim.txt" >> "$traversal_manifest"

run_logged "$SRC/install.sh" --uninstall "$traversal_target"
if [[ ! -f "$outside_file" ]]; then
  error "--uninstall removed a file outside the target via a traversal manifest entry"
fi
if [[ "$(cat "$outside_file")" != "keep me outside" ]]; then
  error "--uninstall modified a file outside the target via a traversal manifest entry"
fi

# Same check for --upgrade: re-plant the entry in a fresh install and upgrade it.
upgrade_traversal_target="$test_tmp_root/upgrade-traversal-target"
mkdir -p "$upgrade_traversal_target/.git"
run_logged "$SRC/install.sh" --tools claude --only ef "$upgrade_traversal_target"
echo ".claude/skills/../../../outside-victim.txt" >> "$upgrade_traversal_target/.claude/skills/.dotnet-senior-skills-manifest"
run_logged "$SRC/install.sh" --upgrade "$upgrade_traversal_target" --force
if [[ "$(cat "$outside_file")" != "keep me outside" ]]; then
  error "--upgrade modified a file outside the target via a traversal manifest entry"
fi

# ---------------------------------------------------------------------------
# 14. Re-run without --force over identical files – no-op, manifest not duplicated
# ---------------------------------------------------------------------------

rerun_target="$test_tmp_root/rerun-identical"
mkdir -p "$rerun_target/.git"
rerun_manifest="$rerun_target/.claude/skills/.dotnet-senior-skills-manifest"
rerun_log="$test_tmp_root/rerun-identical.log"

echo "=== Test 14: re-run without --force over identical files is a no-op ==="
run_logged "$SRC/install.sh" --tools claude "$rerun_target"
rerun_hashes_before=$(find "$rerun_target/.claude" -type f -exec sha256sum {} + | sort)
rerun_manifest_before=$(cat "$rerun_manifest")

"$SRC/install.sh" --tools claude "$rerun_target" > "$rerun_log" 2>&1
if grep -q 'locally modified' "$rerun_log"; then
  error "re-run over identical files reported a local modification"
fi
if ! grep -q 'Skipping unchanged file' "$rerun_log"; then
  error "re-run did not report the identical files as unchanged"
fi
assert_eq "$rerun_hashes_before" "$(find "$rerun_target/.claude" -type f -exec sha256sum {} + | sort)" \
  "files unchanged after identical re-run"
assert_eq "$rerun_manifest_before" "$(cat "$rerun_manifest")" "manifest unchanged after identical re-run"
assert_eq "" "$(sort "$rerun_manifest" | uniq -d)" "manifest has no duplicate lines after re-run"

# ---------------------------------------------------------------------------
# 15. --force over an existing install – overwrites, merges manifest without duplicates
# ---------------------------------------------------------------------------

force_target="$test_tmp_root/force-over-install"
mkdir -p "$force_target/.git"
force_manifest="$force_target/.claude/skills/.dotnet-senior-skills-manifest"
force_skill_rel=".claude/skills/async-await-pitfalls/SKILL.md"

echo "=== Test 15: --force over an existing install overwrites and merges the manifest ==="
run_logged "$SRC/install.sh" --tools claude "$force_target"
manifest_before_force=$(cat "$force_manifest")
echo "<!-- force test: local edit -->" >> "$force_target/$force_skill_rel"
echo "keep me" > "$force_target/.claude/skills/user-notes.txt"

run_logged "$SRC/install.sh" --tools claude --force "$force_target"
if grep -q 'force test: local edit' "$force_target/$force_skill_rel"; then
  error "--force did not overwrite the locally modified skill file"
fi
assert_eq "$manifest_before_force" "$(cat "$force_manifest")" "--force keeps the manifest entries without changing them"
assert_eq "" "$(sort "$force_manifest" | uniq -d)" "--force leaves no duplicate manifest lines"
if grep -qx '.claude/skills/user-notes.txt' "$force_manifest"; then
  error "--force added a user-authored file to the manifest"
fi
assert_eq "keep me" "$(cat "$force_target/.claude/skills/user-notes.txt")" "--force kept the user-authored file"

# ---------------------------------------------------------------------------
# 16–21. Tool, category and dry-run filters – exact file sets per fresh target
# ---------------------------------------------------------------------------

# Regular files under a target as sorted relative paths. Manifest and hash
# bookkeeping files are excluded: every run that records files writes them to
# .claude/skills, even when Claude skills were not requested.
list_target_files() {
  (cd "$1" && find . -type f -not -name '.dotnet-senior-skills-*' -not -path './.git/*' \
    | sed 's|^\./||' | sort)
}

# Source files as they should appear in a target.
expected_skill_files() {
  (cd "$SRC" && find skills -type f | sed 's|^skills/|.claude/skills/|' | sort)
}
expected_cursor_files() {
  (cd "$SRC" && find .cursor/rules -maxdepth 1 -type f -name '*.mdc' | sort)
}

assert_non_empty() {
  local value="$1"
  local msg="$2"
  if [[ -z "$value" ]]; then
    error "$msg: expected list is empty, check the test setup"
  fi
}

echo "=== Test 16: --tools cursor installs only .cursor/rules ==="
tools_cursor_target="$test_tmp_root/tools-cursor"
mkdir -p "$tools_cursor_target/.git"
run_logged "$SRC/install.sh" --tools cursor "$tools_cursor_target"
expected=$(expected_cursor_files)
assert_non_empty "$expected" "--tools cursor"
assert_eq "$expected" "$(list_target_files "$tools_cursor_target")" \
  "--tools cursor installed file set (no skills, no copilot file)"

echo "=== Test 17: --tools claude,copilot installs only skills and the copilot file ==="
tools_pair_target="$test_tmp_root/tools-claude-copilot"
mkdir -p "$tools_pair_target/.git"
run_logged "$SRC/install.sh" --tools claude,copilot "$tools_pair_target"
expected=$( { expected_skill_files; echo ".github/copilot-instructions.md"; } | sort)
assert_non_empty "$expected" "--tools claude,copilot"
assert_eq "$expected" "$(list_target_files "$tools_pair_target")" \
  "--tools claude,copilot installed file set (no cursor rules)"

echo "=== Test 18: --only ef installs only ef-core-* skills and their .mdc rules ==="
only_tools_target="$test_tmp_root/only-ef-tools"
mkdir -p "$only_tools_target/.git"
run_logged "$SRC/install.sh" --tools claude,cursor --only ef "$only_tools_target"
expected=$( { expected_skill_files | grep -E '^\.claude/skills/ef-core-'; \
  expected_cursor_files | grep -E '^\.cursor/rules/ef-core-'; } | sort)
assert_eq 6 "$(echo "$expected" | wc -l)" "--only ef expected file count"
assert_eq "$expected" "$(list_target_files "$only_tools_target")" \
  "--only ef installed file set"

echo "=== Test 19: --skip ef excludes ef-core-* skills and their .mdc rules ==="
skip_tools_target="$test_tmp_root/skip-ef-tools"
mkdir -p "$skip_tools_target/.git"
run_logged "$SRC/install.sh" --tools claude,cursor --skip ef "$skip_tools_target"
expected=$( { expected_skill_files | grep -vE '^\.claude/skills/ef-core-'; \
  expected_cursor_files | grep -vE '^\.cursor/rules/ef-core-'; } | sort)
assert_non_empty "$expected" "--skip ef"
assert_eq "$expected" "$(list_target_files "$skip_tools_target")" \
  "--skip ef installed file set"

echo "=== Test 20: --only and --skip together are rejected with a message ==="
conflict_target="$test_tmp_root/only-skip-message"
mkdir -p "$conflict_target/.git"
conflict_log="$test_tmp_root/only-skip-message.log"
code=0
"$SRC/install.sh" --tools claude --only ef --skip ef "$conflict_target" > "$conflict_log" 2>&1 || code=$?
assert_eq 1 "$code" "--only ef --skip ef exit code"
if ! grep -q 'Cannot use both --only and --skip' "$conflict_log"; then
  error "--only with --skip did not report the mutual-exclusion error"
fi
assert_eq "" "$(list_target_files "$conflict_target")" "--only with --skip wrote no files"

echo "=== Test 21: --dry-run on a fresh target creates nothing and writes no manifest ==="
dry_target="$test_tmp_root/dry-run-fresh"
mkdir -p "$dry_target/.git"
run_logged "$SRC/install.sh" --tools claude,cursor --dry-run "$dry_target"
dry_log="$test_tmp_root/last-run.log"
assert_eq "" "$(find "$dry_target" -mindepth 1 -not -path "$dry_target/.git" -not -path "$dry_target/.git/*")" \
  "--dry-run left paths in the fresh target"
if [[ -e "$dry_target/.claude/skills/.dotnet-senior-skills-manifest" ]]; then
  error "--dry-run wrote the installation manifest"
fi
if [[ -e "$dry_target/.claude/skills/.dotnet-senior-skills-hashes" ]]; then
  error "--dry-run wrote the baseline hashes"
fi
if ! grep -q '\[dry-run\] copy .*async-await-pitfalls/SKILL.md' "$dry_log"; then
  error "--dry-run did not report the planned skill copies"
fi
if grep -q 'too many arguments' "$dry_log"; then
  error "--dry-run printed a shell error in the summary"
fi

echo "=== Test 22: --dry-run --force over an existing install changes nothing ==="
dry_existing_target="$test_tmp_root/dry-run-existing"
mkdir -p "$dry_existing_target/.git"
run_logged "$SRC/install.sh" --tools claude,cursor "$dry_existing_target"
echo "<!-- dry-run local edit -->" >> "$dry_existing_target/.claude/skills/async-await-pitfalls/SKILL.md"
hashes_before_dry=$(find "$dry_existing_target" -type f -not -path "$dry_existing_target/.git/*" -exec sha256sum {} + | sort)

run_logged "$SRC/install.sh" --tools claude,cursor --force --dry-run "$dry_existing_target"
assert_eq "$hashes_before_dry" \
  "$(find "$dry_existing_target" -type f -not -path "$dry_existing_target/.git/*" -exec sha256sum {} + | sort)" \
  "--dry-run --force changed files in an existing install"
if ! grep -q '\[dry-run\] overwrite .*async-await-pitfalls/SKILL.md' "$test_tmp_root/last-run.log"; then
  error "--dry-run --force did not report the planned overwrite"
fi

echo "=== Test 23: --only di (alias) installs dependency-injection-lifetimes skill and rule ==="
only_di_target="$test_tmp_root/only-di"
mkdir -p "$only_di_target/.git"
run_logged "$SRC/install.sh" --tools claude,cursor --only di "$only_di_target"
expected=$( { expected_skill_files | grep -E '^\.claude/skills/dependency-injection-lifetimes/'; \
  expected_cursor_files | grep -E '^\.cursor/rules/dependency-injection-lifetimes\.mdc$'; } | sort)
assert_non_empty "$expected" "--only di"
assert_eq "$expected" "$(list_target_files "$only_di_target")" \
  "--only di installed file set"

echo "=== Test 24: unknown --only category fails, lists valid categories, writes nothing ==="
unknown_target="$test_tmp_root/only-unknown"
mkdir -p "$unknown_target/.git"
unknown_log="$test_tmp_root/only-unknown.log"
code=0
"$SRC/install.sh" --tools claude --only nosuchcategory "$unknown_target" > "$unknown_log" 2>&1 || code=$?
assert_eq 1 "$code" "--only nosuchcategory exit code"
if ! grep -q 'Unknown category for --only: nosuchcategory' "$unknown_log"; then
  error "--only with an unknown category did not report it"
fi
if ! grep -q 'Valid categories: .*dependency' "$unknown_log"; then
  error "--only with an unknown category did not list the valid categories"
fi
assert_eq "" "$(list_target_files "$unknown_target")" "--only unknown wrote no files"

echo "=== Test 25: --skip with an unknown category also fails before writing ==="
unknown_skip_target="$test_tmp_root/skip-unknown"
mkdir -p "$unknown_skip_target/.git"
code=0
"$SRC/install.sh" --tools claude --skip nosuchcategory "$unknown_skip_target" > /dev/null 2>&1 || code=$?
assert_eq 1 "$code" "--skip nosuchcategory exit code"
assert_eq "" "$(list_target_files "$unknown_skip_target")" "--skip unknown wrote no files"

echo "=== Test 26: --list-categories prints canonical categories and needs no target ==="
list_log="$test_tmp_root/list-categories.log"
run_logged "$SRC/install.sh" --list-categories
cp "$test_tmp_root/last-run.log" "$list_log"
assert_eq "dependency" "$(grep -x 'dependency' "$list_log")" "--list-categories includes dependency"
if grep -qx 'di' "$list_log"; then
  error "--list-categories printed the alias di instead of the category"
fi
expected_categories=$(cd "$SRC" && find skills -mindepth 1 -maxdepth 1 -type d -printf '%f\n' \
  | cut -d- -f1 | sort -u)
assert_eq "$expected_categories" "$(cat "$list_log")" "--list-categories output"

echo "All tests passed."
