#!/usr/bin/env bash
# Test script for the README table generator
set -euo pipefail

echo "=== Testing README Table Generator ==="
echo

# Test 1: Generator runs without errors
echo "Test 1: Generator executes successfully"
./scripts/gen-readme-table.sh
echo "✓ Test 1 passed"
echo

# Test 2: Generator exits with 0 when table is up to date
if ./scripts/gen-readme-table.sh >/dev/null 2>&1; then
  echo "✓ Test 2 passed: Generator exits with code 0 when table is up to date"
else
  echo "✗ Test 2 failed: Generator should exit with code 0 when table is up to date"
  exit 1
fi
echo

# Test 3: Generator updates table when README is modified
echo "Test 3: Generator updates outdated table"
cp README.md README.md.test_backup
# Simulate drift by removing the last skill entry from the table
if grep -q "| \[.*\](skills/" README.md; then
  # Remove the last skill line in the table
  sed -i '/^| \[.*\](skills\//,/^| --- | --- |/!b' README.md
  sed -i '/^| \[.*\](skills\//,$!b;/^| \[.*\](skills\//{:a;N;/^| --- | --- |/!ba;s/\n/\\n/;s/.*\n//}' README.md
fi
if ./scripts/gen-readme-table.sh >/dev/null 2>&1; then
  # Check that the table was regenerated (should have all skills now)
  skill_count=$(find skills -name "SKILL.md" | wc -l)
  table_count=$(grep -c "| \[.*\](skills/" README.md || true)
  if [ "$skill_count" -eq "$table_count" ]; then
    echo "✓ Test 3 passed: Generator updates outdated table"
  else
    echo "✗ Test 3 failed: Generator should have updated all skills"
    mv README.md.test_backup README.md
    exit 1
  fi
else
  echo "✗ Test 3 failed: Generator should update the table"
  mv README.md.test_backup README.md
  exit 1
fi
# Restore the correct table
mv README.md README.md.new && mv README.md.test_backup README.md
mv README.md.new README.md
echo

# Test 4: Generator validates all skill files have required frontmatter
echo "Test 4: Generator validates skill frontmatter"
missing_name=false
for skill in skills/*/SKILL.md; do
  if ! grep -q "^name:" "$skill"; then
    echo "✗ Test 4 failed: Missing name in $skill"
    missing_name=true
  fi
  if ! grep -q "^description:" "$skill"; then
    echo "✗ Test 4 failed: Missing description in $skill"
    missing_name=true
  fi
done
if [ "$missing_name" = false ]; then
  echo "✓ Test 4 passed: All skill files have required frontmatter"
else
  exit 1
fi
echo

# Test 5: Generator produces valid markdown table
echo "Test 5: Generator produces valid markdown table"
./scripts/gen-readme-table.sh
if grep -q "| Skill | Covers |" README.md && grep -q "| --- | --- |" README.md; then
  echo "✓ Test 5 passed: Table has correct markdown structure"
else
  echo "✗ Test 5 failed: Table structure is incorrect"
  exit 1
fi
echo

# Test 6: All skills are included in the table
echo "Test 6: All skills are included in the table"
skill_count=$(find skills -name "SKILL.md" | wc -l)
table_count=$(grep -c "| \[.*\](skills/" README.md || true)
if [ "$skill_count" -eq "$table_count" ]; then
  echo "✓ Test 6 passed: All $skill_count skills are in the table"
else
  echo "✗ Test 6 failed: Expected $skill_count skills, found $table_count in table"
  exit 1
fi
echo

# The tests below run the generator on throwaway fixture repos, never on the real README.
TMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TMP_ROOT"' EXIT

# Create a minimal repo layout (generator script, two skills, README with stale table) under $1
make_fixture() {
  local dir=$1
  mkdir -p "$dir/scripts" "$dir/skills/aa-one" "$dir/skills/bb-two"
  cp scripts/gen-readme-table.sh "$dir/scripts/"
  printf -- '---\nname: aa-one\ndescription: Covers A | B and C\n---\n\nbody\n' > "$dir/skills/aa-one/SKILL.md"
  printf -- '---\nname: bb-two\ndescription: Plain text\n---\n\nbody\n' > "$dir/skills/bb-two/SKILL.md"
  printf '# Title\n\n## Install\n\nx\n\n## Skills\n\n| stale |\n\n## Sample rules\n\nmore\n\n## License\n' > "$dir/README.md"
}

# Test 7: Pipes in descriptions are escaped as \| so the table cell is not split
echo "Test 7: Pipe characters in descriptions are escaped"
fixture="$TMP_ROOT/escape"
make_fixture "$fixture"
(cd "$fixture" && ./scripts/gen-readme-table.sh >/dev/null)
if grep -qF '| [aa-one](skills/aa-one/SKILL.md) | Covers A \| B and C |' "$fixture/README.md" \
  && ! grep -qF '\\|' "$fixture/README.md"; then
  echo "✓ Test 7 passed: Pipes are escaped once (\\|)"
else
  echo "✗ Test 7 failed: Expected 'Covers A \\| B and C' with a single backslash"
  grep 'aa-one' "$fixture/README.md" || true
  exit 1
fi
echo

# Test 8: Skill paths containing spaces are processed correctly
echo "Test 8: Checkout path with spaces"
fixture="$TMP_ROOT/with spaces/repo"
make_fixture "$fixture"
if (cd "$TMP_ROOT" && "$fixture/scripts/gen-readme-table.sh" >/dev/null) \
  && [ "$(grep -c '^| \[' "$fixture/README.md")" -eq 2 ] \
  && grep -qF '| [bb-two](skills/bb-two/SKILL.md) | Plain text |' "$fixture/README.md"; then
  echo "✓ Test 8 passed: Both skills generated from a path containing spaces"
else
  echo "✗ Test 8 failed: Generator broke on a path containing spaces"
  exit 1
fi
echo

# Test 9: README with ## Skills but no ## Sample rules gets the table inserted, not duplicated
echo "Test 9: Missing Sample rules marker does not duplicate the table"
fixture="$TMP_ROOT/no-marker"
make_fixture "$fixture"
printf '# Title\n\n## Skills\n\n| Skill | Covers |\n| --- | --- |\n| [old](skills/old/SKILL.md) | x |\n\n## License\n' > "$fixture/README.md"
(cd "$fixture" && ./scripts/gen-readme-table.sh >/dev/null)
heading_count=$(grep -c '^## Skills$' "$fixture/README.md" || true)
row_count=$(grep -c '^| \[' "$fixture/README.md" || true)
if [ "$heading_count" -eq 1 ] && [ "$row_count" -eq 2 ] \
  && ! grep -qF '[old]' "$fixture/README.md" && grep -q '^## License$' "$fixture/README.md"; then
  echo "✓ Test 9 passed: Table replaced in place, single heading, following section kept"
else
  echo "✗ Test 9 failed: headings=$heading_count rows=$row_count"
  cat "$fixture/README.md"
  exit 1
fi
echo

# Test 10: A second run leaves README byte-for-byte unchanged
echo "Test 10: Generator is idempotent"
fixture="$TMP_ROOT/idempotent"
make_fixture "$fixture"
(cd "$fixture" && ./scripts/gen-readme-table.sh >/dev/null)
cp "$fixture/README.md" "$TMP_ROOT/after-first-run.md"
(cd "$fixture" && ./scripts/gen-readme-table.sh >/dev/null)
if cmp -s "$TMP_ROOT/after-first-run.md" "$fixture/README.md"; then
  echo "✓ Test 10 passed: Second run leaves README unchanged"
else
  echo "✗ Test 10 failed: Second run modified README"
  exit 1
fi
echo

echo "=== All Tests Passed! ==="
echo

echo "Summary:"
echo "- Generator script works correctly"
echo "- Updates README table from skill frontmatter"
echo "- Validates all skill files"
echo "- Produces valid markdown"
echo "- Includes all skills"
