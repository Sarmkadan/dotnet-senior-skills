#!/usr/bin/env bash
set -euo pipefail

# Generate README skill table from skill frontmatter
# This script reads each skill's SKILL.md file and generates a markdown table
# The table is written between marker comments in README.md

SKILLS_DIR="$(dirname "$0")/../skills"
README_FILE="$(dirname "$0")/../README.md"

# Check if skills directory exists
if [ ! -d "$SKILLS_DIR" ]; then
  echo "ERROR: Skills directory not found at $SKILLS_DIR" >&2
  exit 1
fi

# Check if README file exists
if [ ! -f "$README_FILE" ]; then
  echo "ERROR: README.md not found at $README_FILE" >&2
  exit 1
fi

# Create temporary file for new table
temp_table=$(mktemp)

# Write header to temp file
cat > "$temp_table" << 'EOF'
## Skills

| Skill | Covers |
| --- | --- |
EOF


if ! find "$SKILLS_DIR" -name "SKILL.md" -type f -print -quit | grep -q .; then
  echo "ERROR: No SKILL.md files found in $SKILLS_DIR" >&2
  rm -f "$temp_table"
  exit 1
fi

# Process each skill file. NUL-delimited so paths with spaces survive word splitting.
# The loop runs in a pipeline subshell: its 'exit 1' fails the pipeline, and set -e stops the script.
find "$SKILLS_DIR" -name "SKILL.md" -type f -print0 | sort -z | while IFS= read -r -d '' skill_file; do
  # Extract frontmatter
  if ! grep -q "^name:" "$skill_file"; then
    echo "ERROR: Missing 'name:' field in $skill_file" >&2
    rm -f "$temp_table"
    exit 1
  fi

  if ! grep -q "^description:" "$skill_file"; then
    echo "ERROR: Missing 'description:' field in $skill_file" >&2
    rm -f "$temp_table"
    exit 1
  fi

  # Extract name
  name=$(grep "^name:" "$skill_file" | sed 's/^name:[[:space:]]*//' | tr -d '"' | sed 's/[[:space:]]*$//' | head -1)

  # Validate name is not empty
  if [ -z "$name" ]; then
    echo "ERROR: Empty name field in $skill_file" >&2
    rm -f "$temp_table"
    exit 1
  fi

  # Extract description (value after description: on the same line)
  description=$(grep "^description:" "$skill_file" | sed 's/^description:[[:space:]]*//' | sed 's/[[:space:]]*$//' | head -1)

  # Validate description is not empty
  if [ -z "$description" ]; then
    echo "ERROR: Empty description field in $skill_file" >&2
    rm -f "$temp_table"
    exit 1
  fi

  # Escape pipe characters in description for markdown table
  description_escaped=$(echo "$description" | sed 's/|/\\|/g')


  # Get relative path for link
  rel_path=$(echo "$skill_file" | sed "s|^$SKILLS_DIR/||" | sed 's|/SKILL.md$||')


  # Write to temp file
  echo "| [$name](skills/$rel_path/SKILL.md) | $description_escaped |" >> "$temp_table"
done

# Build the complete new README, then compare it with the current one.
# Comparing whole files (not an extracted range) keeps a second run a no-op for every layout.
new_readme=$(mktemp)
skills_line=$(grep -n '^## Skills[[:space:]]*$' "$README_FILE" | head -n 1 | cut -d: -f1 || true)

if [ -z "$skills_line" ]; then
  # No "## Skills" heading: append the section at the end
  cat "$README_FILE" > "$new_readme"
  echo "" >> "$new_readme"
  cat "$temp_table" >> "$new_readme"
else
  # Replace the section from the heading up to the next "## " heading (or EOF).
  # The table heading itself comes from $temp_table, so it is never duplicated.
  next_line=$(awk -v start="$skills_line" 'NR > start && /^## / { print NR; exit }' "$README_FILE")
  head -n $((skills_line - 1)) "$README_FILE" > "$new_readme"
  cat "$temp_table" >> "$new_readme"
  if [ -n "$next_line" ]; then
    tail -n +"$next_line" "$README_FILE" >> "$new_readme"
  fi
fi

if cmp -s "$new_readme" "$README_FILE"; then
  echo "README table is up to date"
  rm -f "$temp_table" "$new_readme"
  exit 0
fi

echo "Updating README table..."
mv "$new_readme" "$README_FILE"
echo "✓ README table updated successfully"
rm -f "$temp_table"
exit 0
