#!/usr/bin/env bash
# Usage: ./install.sh [--tools TOOLS] [--only CATEGORIES] [--skip CATEGORIES] [--list-categories] [--force] [--dry-run] [--uninstall /path] [--upgrade /path] <target-project-dir>
# Installs Claude Code skills, Cursor rules, and Copilot instructions into a target project.
#
# Options:
# --tools TOOLS Comma-separated list of tool formats to install (claude,cursor,copilot,agents,windsurf,cline). Default: all detected tools
# --only CATEGORIES Comma-separated list of skill categories to install (e.g., ef,async,di). Unknown names are an error.
# --skip CATEGORIES Comma-separated list of skill categories to skip (e.g., ef,globalization). Unknown names are an error.
# --list-categories Print the valid category names (derived from skills/) and exit
# --force Overwrite existing files without prompting
# --dry-run Perform detection and checks, then print file operations without changing the target
# --uninstall /path Remove files previously installed by this installer
# --upgrade /path Upgrade files previously installed by this installer
#
# Environment variables:
# SKIP_VALIDATION Skip project validation checks

set -euo pipefail

# --- Argument parsing ---
TARGET=""
FORCE=false
UNINSTALL=false
UNINSTALL_PATH=""
UPGRADE=false
UPGRADE_PATH=""
TOOLS=""
ONLY_CATEGORIES=""
SKIP_CATEGORIES=""
DRY_RUN=false
LIST_CATEGORIES=false

# --- Source directory ---
SRC="$(cd "$(dirname "$0")" && pwd)"

# --- Helper functions ---

# Extract category from skill directory name
# e.g., "ef-core-transactions-and-concurrency" -> "ef"
# e.g., "async-await-pitfalls" -> "async"
# e.g., "globalization-and-culture" -> "globalization"
extract_category() {
  local dir_name="$1"

  # Remove leading path if present
  dir_name=$(basename "$dir_name")

  # Extract first segment before dash
  category=$(echo "$dir_name" | cut -d'-' -f1)

  # Normalize to lowercase
  echo "$category" | tr '[:upper:]' '[:lower:]'
}

# Short names accepted by --only/--skip that differ from the category a skill directory yields.
# Keep in step with the CATEGORY_MAP keys in generate_agent_formats.py.
category_alias() {
  case "$1" in
    di) echo "dependency" ;;
    ef-core) echo "ef" ;;
    *) echo "$1" ;;
  esac
}

# Distinct category names derived from the skills/ directory names, one per line.
list_skill_categories() {
  local skill_dir
  for skill_dir in "$SRC/skills"/*/; do
    if [ -d "$skill_dir" ]; then
      extract_category "$skill_dir"
    fi
  done | sort -u
}

# Validate a --only/--skip value and store it in RESOLVED_CATEGORIES as canonical category
# names. Exits 1 listing the valid categories if any name matches none, so a typo cannot
# silently install zero files.
resolve_category_filter() {
  local option="$1"
  local value="$2"
  local valid name canonical

  valid=$(list_skill_categories)
  RESOLVED_CATEGORIES=""
  for name in $(echo "$value" | tr ',' ' '); do
    canonical=$(category_alias "$name")
    if ! grep -qxF -- "$canonical" <<< "$valid"; then
      echo "Error: Unknown category for $option: $name" >&2
      echo "Valid categories: $(paste -sd, - <<< "$valid")" >&2
      echo "Aliases: di=dependency, ef-core=ef" >&2
      exit 1
    fi
    RESOLVED_CATEGORIES="${RESOLVED_CATEGORIES:+$RESOLVED_CATEGORIES,}$canonical"
  done

  if [ -z "$RESOLVED_CATEGORIES" ]; then
    echo "Error: $option requires at least one category" >&2
    echo "Valid categories: $(paste -sd, - <<< "$valid")" >&2
    exit 1
  fi
}

# Check if a category should be included based on --only and --skip filters
should_install_category() {
  local category="$1"

  # If --only is specified, only install matching categories
  if [ -n "$ONLY_CATEGORIES" ]; then
    for filter in $(echo "$ONLY_CATEGORIES" | tr ',' ' '); do
      if [ "$category" = "$filter" ]; then
        return 0  # Include this category
      fi
    done
    return 1  # Exclude this category
  fi

  # If --skip is specified, exclude matching categories
  if [ -n "$SKIP_CATEGORIES" ]; then
    for filter in $(echo "$SKIP_CATEGORIES" | tr ',' ' '); do
      if [ "$category" = "$filter" ]; then
        return 1  # Exclude this category
      fi
    done
  fi

  # Default: include the category
  return 0
}

validate_path_exists() {
  local path="$1"
  if [ ! -d "$path" ]; then
    echo "Error: Target directory does not exist: $path" >&2
    exit 1
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    --tools)
      shift
      if [ $# -gt 0 ] && [ "$(echo "$1" | cut -c1)" != "-" ]; then
        TOOLS="$1"
        shift
      else
        echo "Error: --tools requires a comma-separated list of tools" >&2
        echo "Usage: $0 --tools claude,cursor,copilot <target>" >&2
        exit 1
      fi
      ;;
    --only)
      shift
      if [ $# -gt 0 ] && [ "$(echo "$1" | cut -c1)" != "-" ]; then
        ONLY_CATEGORIES="$1"
        shift
      else
        echo "Error: --only requires a comma-separated list of categories" >&2
        echo "Usage: $0 --only ef,async <target>" >&2
        exit 1
      fi
      ;;
    --skip)
      shift
      if [ $# -gt 0 ] && [ "$(echo "$1" | cut -c1)" != "-" ]; then
        SKIP_CATEGORIES="$1"
        shift
      else
        echo "Error: --skip requires a comma-separated list of categories" >&2
        echo "Usage: $0 --skip ef,globalization <target>" >&2
        exit 1
      fi
      ;;
    --list-categories)
      LIST_CATEGORIES=true
      shift
      ;;
    --force)
      FORCE=true
      shift
      ;;
    --dry-run)
      DRY_RUN=true
      shift
      ;;
    --uninstall)
      UNINSTALL=true
      shift
      if [ $# -gt 0 ] && [ "$(echo "$1" | cut -c1)" != "-" ]; then
        UNINSTALL_PATH="$1"
        shift
      else
        echo "Error: --uninstall requires a path argument" >&2
        echo "Usage: $0 --uninstall /path/to/uninstall" >&2
        exit 1
      fi
      ;;
    --upgrade)
      UPGRADE=true
      shift
      if [ $# -gt 0 ] && [ "$(echo "$1" | cut -c1)" != "-" ]; then
        UPGRADE_PATH="$1"
        shift
      else
        echo "Error: --upgrade requires a path argument" >&2
        echo "Usage: $0 --upgrade /path/to/upgrade" >&2
        exit 1
      fi
      ;;
    --*)
      echo "Unknown option: $1" >&2
      echo "Usage: $0 [--tools TOOLS] [--only CATEGORIES] [--skip CATEGORIES] [--list-categories] [--force] [--dry-run] [--uninstall /path] [--upgrade /path] <target-project-dir>" >&2
      exit 1
      ;;
    *)
      if [ -z "$TARGET" ]; then
        TARGET="$1"
        shift
      else
        echo "Multiple targets specified" >&2
        exit 1
      fi
      ;;
  esac
done

# --- List categories (no target needed) ---
if [ "$LIST_CATEGORIES" = true ]; then
  list_skill_categories
  exit 0
fi

# --- Tool detection and validation ---
# Auto-detect tools if --tools flag is not provided
if [ -z "$TOOLS" ]; then
  # Check for .claude directory in target project
  if [ -d "$TARGET/.claude" ]; then
    TOOLS="claude"
  fi

  # Check for .cursor directory in target project
  if [ -d "$TARGET/.cursor" ]; then
    if [ -z "$TOOLS" ]; then
      TOOLS="cursor"
    else
      TOOLS="$TOOLS,cursor"
    fi
  fi

  # Check for .github/copilot-instructions.md in target project
  if [ -f "$TARGET/.github/copilot-instructions.md" ]; then
    if [ -z "$TOOLS" ]; then
      TOOLS="copilot"
    else
      TOOLS="$TOOLS,copilot"
    fi
  fi


# Check for AGENTS.md in source directory (indicates new format support)
if [ -f "$SRC/AGENTS.md" ]; then
if [ -z "$TOOLS" ]; then
TOOLS="agents"
else
TOOLS="$TOOLS,agents"
fi
fi

# If no tools detected, default to all six formats
  # If no tools detected, default to all three
  if [ -z "$TOOLS" ]; then
    TOOLS="claude,cursor,copilot,agents,windsurf,cline"
  fi

  # Normalize detected tools to lowercase
  TOOLS=$(echo "$TOOLS" | tr '[:upper:]' '[:lower:]')
fi

# Parse --tools argument
# Normalize tools to lowercase
TOOLS=$(echo "$TOOLS" | tr '[:upper:]' '[:lower:]')

# Validate tools
for tool in $(echo "$TOOLS" | tr ',' ' '); do
  case "$tool" in
    claude|cursor|copilot|agents|windsurf|cline)
      # Valid tool
      ;;
    *)
      echo "Error: Invalid tool specified: $tool" >&2
      echo "Valid tools: claude, cursor, copilot, agents, windsurf, cline" >&2
      exit 1
      ;;
  esac
done

# Parse --only and --skip arguments
if [ -n "$ONLY_CATEGORIES" ] && [ -n "$SKIP_CATEGORIES" ]; then
  echo "Error: Cannot use both --only and --skip together" >&2
  exit 1
fi

# Normalize categories to lowercase, then map aliases and reject unknown names
if [ -n "$ONLY_CATEGORIES" ]; then
  ONLY_CATEGORIES=$(echo "$ONLY_CATEGORIES" | tr '[:upper:]' '[:lower:]')
  resolve_category_filter --only "$ONLY_CATEGORIES"
  ONLY_CATEGORIES="$RESOLVED_CATEGORIES"
fi

if [ -n "$SKIP_CATEGORIES" ]; then
  SKIP_CATEGORIES=$(echo "$SKIP_CATEGORIES" | tr '[:upper:]' '[:lower:]')
  resolve_category_filter --skip "$SKIP_CATEGORIES"
  SKIP_CATEGORIES="$RESOLVED_CATEGORIES"
fi

# Validate a manifest entry before it is used to touch the target. The manifest lives in
# the target tree and may come from an untrusted clone, so an entry must be a relative
# path under a known install prefix, contain no ".." segment, and resolve inside $1.
manifest_entry_is_safe() {
  local base="$1"
  local rel="$2"
  local resolved_base resolved

  case "$rel" in
    /*) return 1 ;;
  esac
  case "/$rel/" in
    */../*) return 1 ;;
  esac
  case "$rel" in
    .claude/skills/*|.cursor/rules/*|.windsurfrules/*|.clinerules/*) ;;
    .github/copilot-instructions.md|AGENTS.md) ;;
    *) return 1 ;;
  esac

  resolved_base=$(realpath -m -- "$base")
  resolved=$(realpath -m -- "$base/$rel")
  case "$resolved" in
    "$resolved_base"/*) return 0 ;;
  esac
  return 1
}

# Handle uninstall mode
if [ "$UNINSTALL" = true ]; then
  if [ -z "$UNINSTALL_PATH" ]; then
    echo "usage: $0 --uninstall /path/to/uninstall" >&2
    exit 1
  fi
  validate_path_exists "$UNINSTALL_PATH"

  MANIFEST_FILE="$UNINSTALL_PATH/.claude/skills/.dotnet-senior-skills-manifest"
  if [ ! -f "$MANIFEST_FILE" ]; then
    echo "Error: No installation manifest found at $MANIFEST_FILE" >&2
    echo "This directory does not appear to have files installed by this installer" >&2
    exit 1
  fi

  echo "Uninstalling files installed by dotnet-senior-skills..." >&2

  # Read manifest and remove each file
  while IFS= read -r line; do
    if [ -n "$line" ]; then
      if ! manifest_entry_is_safe "$UNINSTALL_PATH" "$line"; then
        echo "Warning: Rejected unsafe manifest entry, skipping: $line" >&2
        continue
      fi
      FILE_PATH="$UNINSTALL_PATH/$line"
      if [ -e "$FILE_PATH" ]; then
        if [ "$DRY_RUN" = true ]; then
          echo "[dry-run] remove $FILE_PATH"
        else
          echo "Removing: $FILE_PATH" >&2
          rm -f "$FILE_PATH"
        fi
      else
        echo "Warning: File not found, skipping: $FILE_PATH" >&2
      fi
    fi
  done < "$MANIFEST_FILE"

  # Remove the manifest file itself
  if [ "$DRY_RUN" = true ]; then
    echo "[dry-run] remove $MANIFEST_FILE"
  else
    rm -f "$MANIFEST_FILE"
  fi

  # Remove the upgrade baseline file
  BASELINE_FILE="$UNINSTALL_PATH/.claude/skills/.dotnet-senior-skills-hashes"
  if [ -f "$BASELINE_FILE" ]; then
    if [ "$DRY_RUN" = true ]; then
      echo "[dry-run] remove $BASELINE_FILE"
    else
      rm -f "$BASELINE_FILE"
    fi
  fi

  echo "Uninstallation complete!" >&2
  exit 0
fi

# --- Version information ---
VERSION=""
SOURCE_COMMIT=""

# Read version from VERSION file if it exists
if [ -f "$SRC/VERSION" ]; then
  VERSION=$(cat "$SRC/VERSION" | tr -d '\n' | tr -d '\r')
fi

# Get source commit hash if git is available
if command -v git >/dev/null 2>&1 && [ -d "$SRC/.git" ]; then
  SOURCE_COMMIT=$(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo "")
fi

# If version is still empty, use a default
if [ -z "$VERSION" ]; then
  VERSION="unknown"
fi

# If source commit is empty, use a default
if [ -z "$SOURCE_COMMIT" ]; then
  SOURCE_COMMIT="unknown"
fi

# --- Installation tracking ---
INSTALLED_FILES=""
SKILLS_INSTALLED=0
CURSOR_RULES_INSTALLED=0
COPILOT_INSTRUCTIONS_INSTALLED=0
AGENTS_MD_INSTALLED=0
WINDSURF_RULES_INSTALLED=0
CLINE_RULES_INSTALLED=0
RECORDED_RELS=""

# Function to calculate SHA256 hash of a file
calculate_hash() {
  local file="$1"
  if [ -f "$file" ]; then
    sha256sum "$file" | awk '{print $1}'
  else
    echo ""
  fi
}

# Function to check if file has been modified locally
is_file_modified() {
  local dest_file="$1"
  local src_file="$2"

  if [ ! -f "$dest_file" ]; then
    return 1 # File doesn't exist, not modified
  fi

  if [ ! -f "$src_file" ]; then
    return 1 # Source doesn't exist, can't compare
  fi

  local dest_hash="$(calculate_hash "$dest_file")"
  local src_hash="$(calculate_hash "$src_file")"

  if [ "$dest_hash" != "$src_hash" ]; then
    return 0 # File has been modified
  fi

  return 1 # File hasn't been modified
}

# Function to add version metadata to skill file frontmatter
add_version_metadata() {
  local file_path="$1"
  local version="$2"
  local source_commit="$3"

  # If it's a directory, recursively process all SKILL.md files
  if [ -d "$file_path" ]; then
    find "$file_path" -name "SKILL.md" -type f | while read -r skill_file; do
      add_version_metadata "$skill_file" "$version" "$source_commit"
    done
    return 0
  fi

  # Only process files with frontmatter (SKILL.md files)
  if ! grep -q '^---$' "$file_path" 2>/dev/null; then
    return 0
  fi

  # Check if file already has version metadata
  if grep -q '^version:' "$file_path" 2>/dev/null; then
    return 0
  fi

  if grep -q '^source-commit:' "$file_path" 2>/dev/null; then
    return 0
  fi

  # Create temporary file for processing
  local temp_file="$(mktemp)"

  # Use awk to insert version fields after the frontmatter start marker
  awk -v version="$version" -v commit="$source_commit" '
    BEGIN { added = 0 }
    /^---$/ {
      print
      if (added == 0) {
        print "version: " version
        print "source-commit: " commit
        added = 1
      }
      next
    }
    { print }
  ' "$file_path" > "$temp_file"

  # Replace original file with updated version
  mv "$temp_file" "$file_path"
}

install_with_backup() {
  local src="$1"
  local dest="$2"
  local category="$3"
  local relative_path="$4"
  local prepared action

  # Compare and copy the content that would be installed (skills get version metadata),
  # so an untouched installed skill is recognised as unchanged on a re-run.
  prepared=$(mktemp)
  cp "$src" "$prepared"
  if [ "$category" = "skills" ]; then
    add_version_metadata "$prepared" "$VERSION" "$SOURCE_COMMIT"
  fi

  if [ ! -e "$dest" ]; then
    action="copy"
  elif ! is_file_modified "$dest" "$prepared"; then
    action="unchanged"
  elif [ "$FORCE" = true ]; then
    action="overwrite"
  else
    action="modified"
  fi

  case "$action" in
    unchanged)
      echo "Skipping unchanged file: $dest" >&2
      ;;
    modified)
      echo "Warning: File has been locally modified, skipping to preserve changes: $dest" >&2
      rm -f "$prepared"
      return 0
      ;;
    copy|overwrite)
      if [ "$DRY_RUN" = true ]; then
        echo "[dry-run] $action $dest"
      else
        if [ "$action" = "overwrite" ]; then
          echo "Warning: Overwriting existing file with different content: $dest" >&2
        fi
        mkdir -p "$(dirname "$dest")"
        cp -f "$prepared" "$dest"
      fi
      INSTALLED_FILES="$INSTALLED_FILES $dest"
      case "$category" in
        "skills")
          SKILLS_INSTALLED=$((SKILLS_INSTALLED + 1))
          ;;
        "cursor")
          CURSOR_RULES_INSTALLED=$((CURSOR_RULES_INSTALLED + 1))
          ;;
        "copilot")
          COPILOT_INSTRUCTIONS_INSTALLED=$((COPILOT_INSTRUCTIONS_INSTALLED + 1))
          ;;
      esac
      ;;
  esac

  # Files that are now in place with our content belong in the manifest (and baseline),
  # whether they were just written or were already identical.
  if [ "$action" != "modified" ]; then
    RECORDED_RELS="$RECORDED_RELS$relative_path"$'\n'
  fi

  rm -f "$prepared"
}

# Handle upgrade mode
if [ "$UPGRADE" = true ]; then
  if [ -z "$UPGRADE_PATH" ]; then
    echo "usage: $0 --upgrade /path/to/upgrade" >&2
    exit 1
  fi
  validate_path_exists "$UPGRADE_PATH"

  MANIFEST_FILE="$UPGRADE_PATH/.claude/skills/.dotnet-senior-skills-manifest"
  if [ ! -f "$MANIFEST_FILE" ]; then
    echo "Error: No installation manifest found at $MANIFEST_FILE" >&2
    echo "This directory does not appear to have files installed by this installer" >&2
    exit 1
  fi

  BASELINE_FILE="$UPGRADE_PATH/.claude/skills/.dotnet-senior-skills-hashes"

  echo "Upgrading files installed by dotnet-senior-skills..." >&2

  # Map a manifest path (relative to the target) to its upstream file in $SRC.
  # Target layout mirrors the source layout, except skills: .claude/skills/<x> -> skills/<x>.
  upstream_source_for() {
    case "$1" in
      .claude/skills/.dotnet-senior-skills-*) echo "" ;;
      .claude/skills/*) echo "$SRC/skills/${1#.claude/skills/}" ;;
      .cursor/rules/*|.windsurfrules/*|.clinerules/*|.github/copilot-instructions.md|AGENTS.md) echo "$SRC/$1" ;;
      *) echo "" ;;
    esac
  }

  # Hash recorded at install/upgrade time for a manifest path; empty if none.
  baseline_hash_for() {
    if [ ! -f "$BASELINE_FILE" ]; then
      return 0
    fi
    awk -v r="$1" '{ h = $1; sub(/^[^ ]+ /, ""); if ($0 == r) { print h; exit } }' "$BASELINE_FILE"
  }

  # Upgrade one manifest entry. Appends the entry to NEW_MANIFEST and, when its
  # installed hash is known, to NEW_BASELINE.
  upgrade_entry() {
    local rel="$1"
    local dest="$UPGRADE_PATH/$rel"
    local src tmp recorded current new_hash="" modified=false

    echo "$rel" >> "$NEW_MANIFEST"
    recorded=$(baseline_hash_for "$rel")
    src=$(upstream_source_for "$rel")

    if [ -z "$src" ] || [ ! -f "$src" ]; then
      echo "Warning: No upstream source for $rel, leaving it unchanged" >&2
    elif [ ! -f "$dest" ]; then
      echo "Warning: File not found, skipping: $dest" >&2
    else
      tmp=$(mktemp)
      cp "$src" "$tmp"
      if [[ "$rel" == .claude/skills/* ]]; then
        add_version_metadata "$tmp" "$VERSION" "$SOURCE_COMMIT"
      fi

      if cmp -s "$tmp" "$dest"; then
        echo "Up to date: $dest" >&2
        new_hash=$(calculate_hash "$dest")
      else
        # is_file_modified() compares against the current source, which never matches an
        # installed skill (version metadata is added). Compare against the install-time hash.
        current=$(calculate_hash "$dest")
        if [ -z "$recorded" ] || [ "$current" != "$recorded" ]; then
          modified=true
        fi

        if [ "$modified" = true ] && [ "$FORCE" = false ]; then
          if [ -z "$recorded" ]; then
            echo "Warning: No install record for $dest, cannot verify local changes, skipping (use --force to overwrite)" >&2
          else
            echo "Warning: File has been locally modified, skipping to preserve changes: $dest" >&2
          fi
        elif [ "$DRY_RUN" = true ]; then
          echo "[dry-run] overwrite $dest"
        else
          if [ "$modified" = true ]; then
            echo "Warning: Overwriting locally modified file (--force): $dest" >&2
          fi
          echo "Upgrading: $dest" >&2
          cp -f "$tmp" "$dest"
          new_hash=$(calculate_hash "$dest")
        fi
      fi
      rm -f "$tmp"
    fi

    # Keep the previous record for files that were not written
    if [ -z "$new_hash" ]; then
      new_hash="$recorded"
    fi
    if [ -n "$new_hash" ]; then
      echo "$new_hash $rel" >> "$NEW_BASELINE"
    fi
  }

  MANIFEST_ENTRIES=$(mktemp)
  NEW_MANIFEST=$(mktemp)
  NEW_BASELINE=$(mktemp)

  # Normalise the manifest: older installs wrote it as one line with literal "\n" separators.
  printf '%b\n' "$(cat "$MANIFEST_FILE")" | sed '/^$/d' | awk '!seen[$0]++' > "$MANIFEST_ENTRIES"

  while IFS= read -r rel; do
    if ! manifest_entry_is_safe "$UPGRADE_PATH" "$rel"; then
      echo "Warning: Rejected unsafe manifest entry, skipping: $rel" >&2
      continue
    fi
    upgrade_entry "$rel"
  done < "$MANIFEST_ENTRIES"

  # Install skills added to the repo since the original install
  if [ -d "$SRC/skills" ]; then
    for skill_dir in "$SRC/skills"/*/; do
      if [ ! -d "$skill_dir" ]; then
        continue
      fi
      skill_dir_no_slash="${skill_dir%/}"
      skill_name=$(basename "$skill_dir_no_slash")
      category=$(extract_category "$skill_name")
      if ! should_install_category "$category"; then
        echo "Skipping skill category: $category" >&2
        continue
      fi

      while IFS= read -r skill_file; do
        rel=".claude/skills/$skill_name/${skill_file#$skill_dir_no_slash/}"
        if grep -qxF "$rel" "$MANIFEST_ENTRIES"; then
          continue
        fi
        dest="$UPGRADE_PATH/$rel"
        if [ -e "$dest" ]; then
          echo "Warning: Not installed by dotnet-senior-skills, leaving unchanged: $dest" >&2
          continue
        fi
        if [ "$DRY_RUN" = true ]; then
          echo "[dry-run] copy $dest"
          continue
        fi
        mkdir -p "$(dirname "$dest")"
        cp -f "$skill_file" "$dest"
        add_version_metadata "$dest" "$VERSION" "$SOURCE_COMMIT"
        echo "Installing new file: $dest" >&2
        echo "$rel" >> "$NEW_MANIFEST"
        echo "$(calculate_hash "$dest") $rel" >> "$NEW_BASELINE"
      done < <(find "$skill_dir_no_slash" -type f)
    done
  fi

  if [ "$DRY_RUN" = false ]; then
    cat "$NEW_MANIFEST" > "$MANIFEST_FILE"
    cat "$NEW_BASELINE" > "$BASELINE_FILE"
  fi
  rm -f "$MANIFEST_ENTRIES" "$NEW_MANIFEST" "$NEW_BASELINE"

  echo "Upgrade complete!" >&2
  exit 0
fi

# Handle install mode
if [ -z "$TARGET" ]; then
  echo "usage: $0 [--force] [--uninstall /path] [--upgrade /path] <target-project-dir>" >&2
  exit 1
fi

validate_path_exists "$TARGET"

# --- Enhanced validation ---
if [ -z "${SKIP_VALIDATION+x}" ]; then
  has_project=false
  has_git=false
  has_solution=false
  has_project_file=false

  # Check for .git directory
  if [ -d "$TARGET/.git" ]; then
    has_git=true
  fi

  # Check for solution files (.sln)
  if [ -n "$(find "$TARGET" -maxdepth 1 -name "*.sln" -print -quit 2>/dev/null)" ]; then
    has_solution=true
  fi

  # Check for project files (.csproj, .fsproj, .vbproj)
  if [ -n "$(find "$TARGET" -maxdepth 1 \( -name "*.csproj" -o -name "*.fsproj" -o -name "*.vbproj" \) -print -quit 2>/dev/null)" ]; then
    has_project_file=true
  fi

  # Validate project structure
  if [ "$has_git$has_solution$has_project_file" = "falsefalsefalse" ]; then
    echo "Error: Target directory '$TARGET' does not appear to be a valid project root" >&2
    echo "Expected to find at least one of:" >&2
    echo " - .git directory (git repository)" >&2
    echo " - .sln file (Visual Studio solution)" >&2
    echo " - .csproj/.fsproj/.vbproj file (project file)" >&2
    exit 1
  fi

  if [ "$has_git" = false ] && [ "$has_solution$has_project_file" = "falsefalse" ]; then
    echo "Warning: Target directory '$TARGET' does not appear to be a git repository" >&2
    echo "but contains solution or project files. Proceeding anyway." >&2
  fi
fi

# --- Create target directories ---
if [ "$DRY_RUN" = false ]; then
mkdir -p "$TARGET/.claude/skills" "$TARGET/.cursor/rules" "$TARGET/.github" || {
  echo "Error: Failed to create target directories in $TARGET" >&2
  exit 1
}
fi

# --- Install skills ---
# An existing manifest does not block the run: each file is compared individually
# (identical -> unchanged, modified -> skipped unless --force) and the manifest is merged.
skills_should_install=false
for tool in $(echo "$TOOLS" | tr ',' ' '); do
  if [ "$tool" = "claude" ]; then
    skills_should_install=true
    break
  fi
done

if [ "$skills_should_install" = false ]; then
  echo "Skipping Claude Code skills installation (not requested via --tools)" >&2
elif [ -d "$SRC/skills" ]; then
  if [ "$(ls -A "$SRC/skills" 2>/dev/null)" = "" ]; then
    echo "Error: Source skills directory is empty: $SRC/skills" >&2
    exit 1
  fi

  # Install individual skill directories based on filters
  for skill_dir in "$SRC/skills"/*/; do
    if [ -d "$skill_dir" ]; then
      # Extract category from directory name
      category=$(extract_category "$skill_dir")

      # Check if this category should be installed
      if should_install_category "$category"; then
        # Copy this specific skill directory
        # Remove trailing slash to copy the directory itself
        skill_dir_no_slash="${skill_dir%/}"
skill_name=$(basename "$skill_dir_no_slash")
skill_dest="$TARGET/.claude/skills/$skill_name"
        for skill_file in $(find "$skill_dir_no_slash" -type f); do
          relative_file="${skill_file#$skill_dir_no_slash/}"
          install_with_backup "$skill_file" "$skill_dest/$relative_file" "skills" ".claude/skills/$skill_name/$relative_file"
        done
      else
        echo "Skipping skill category: $category" >&2
      fi
    fi
  done

  # Count installed skill files
  SKILLS_INSTALLED=$(find "$TARGET/.claude/skills" -type f 2>/dev/null | wc -l || true)
else
  echo "Error: Source skills directory not found: $SRC/skills" >&2
  exit 1
fi

# --- Install cursor rules ---
# Install cursor rules only if cursor tool is requested or no --tools filter is specified
cursor_should_install=true

if [ -n "$TOOLS" ]; then
  # Check if cursor tool is requested
  cursor_requested=false
  for tool in $(echo "$TOOLS" | tr ',' ' '); do
    if [ "$tool" = "cursor" ]; then
      cursor_requested=true
      break
    fi
  done

  if [ "$cursor_requested" = false ]; then
    cursor_should_install=false
    echo "Skipping Cursor rules installation (not requested via --tools)" >&2
  fi
fi

if [ "$cursor_should_install" = true ]; then
  if [ -d "$SRC/.cursor/rules" ]; then
    for rule_file in "$SRC/.cursor/rules"/*.mdc; do
      if [ -f "$rule_file" ]; then
        # Extract category from cursor rule filename
        # e.g., "ef-core-transactions-and-concurrency.mdc" -> "ef"
        filename=$(basename "$rule_file")
        category=$(echo "$filename" | cut -d'-' -f1 | tr '[:upper:]' '[:lower:]')

        # Check if this category should be installed
        if should_install_category "$category"; then
          relative_path=".cursor/rules/$filename"
          install_with_backup "$rule_file" "$TARGET/.cursor/rules/$filename" "cursor" "$relative_path"
        else
          echo "Skipping cursor rule category: $category" >&2
        fi
      fi
    done
  fi
fi

# --- Install copilot instructions ---
# Install copilot instructions only if copilot tool is requested or no --tools filter is specified
copilot_should_install=true

if [ -n "$TOOLS" ]; then
  # Check if copilot tool is requested
  copilot_requested=false
  for tool in $(echo "$TOOLS" | tr ',' ' '); do
    if [ "$tool" = "copilot" ]; then
      copilot_requested=true
      break
    fi
  done

  if [ "$copilot_requested" = false ]; then
    copilot_should_install=false
    echo "Skipping Copilot instructions installation (not requested via --tools)" >&2
  fi
fi

if [ "$copilot_should_install" = true ]; then
  if [ -f "$SRC/.github/copilot-instructions.md" ]; then
    # Check if any installed category is covered by copilot instructions
    # The copilot instructions file covers: ef, async, layering, errors, di, configuration, nullability, testing, performance, security, time, disposal, logging, concurrency, background, serialization, http, domain, ef-transactions
    # For simplicity, we'll install it if any category is being installed
    # Users can use --skip to exclude specific categories, but the copilot file is comprehensive
    relative_path=".github/copilot-instructions.md"
    install_with_backup "$SRC/.github/copilot-instructions.md" "$TARGET/.github/copilot-instructions.md" "copilot" "$relative_path"
  fi
fi

# --- Merge manifest and install baseline (hashes used by --upgrade to detect local edits) ---
# Existing entries are kept and this run's entries are appended, without duplicates.
# Baseline hashes are refreshed only for files this run placed or verified; other records are kept.
MANIFEST_FILE="$TARGET/.claude/skills/.dotnet-senior-skills-manifest"
BASELINE_FILE="$TARGET/.claude/skills/.dotnet-senior-skills-hashes"
if [ -n "$RECORDED_RELS" ] && [ "$DRY_RUN" = false ]; then
  recorded_list=$(mktemp)
  merged_manifest=$(mktemp)
  merged_baseline=$(mktemp)

  printf '%s' "$RECORDED_RELS" | sed '/^$/d' > "$recorded_list"

  # Normalise an existing manifest the same way --upgrade does (older installs used literal "\n").
  {
    if [ -f "$MANIFEST_FILE" ]; then
      printf '%b\n' "$(cat "$MANIFEST_FILE")" | sed '/^$/d'
    fi
    cat "$recorded_list"
  } | awk '!seen[$0]++' > "$merged_manifest"

  while IFS= read -r rel; do
    echo "$(calculate_hash "$TARGET/$rel") $rel"
  done < "$recorded_list" > "$merged_baseline"
  if [ -f "$BASELINE_FILE" ]; then
    awk 'NR == FNR { recorded[$0] = 1; next }
         { rel = $0; sub(/^[^ ]+ /, "", rel); if (!(rel in recorded)) print }' \
      "$recorded_list" "$BASELINE_FILE" >> "$merged_baseline"
  fi

  cat "$merged_manifest" > "$MANIFEST_FILE"
  cat "$merged_baseline" > "$BASELINE_FILE"
  rm -f "$recorded_list" "$merged_manifest" "$merged_baseline"
fi

if [ "$DRY_RUN" = true ] && [ -n "$INSTALLED_FILES" ]; then
  echo "[dry-run] copy $TARGET/.claude/skills/.dotnet-senior-skills-manifest"
fi

# --- Summary ---
echo "Installation successful!" >&2
echo "Installed components:" >&2

# Always show skills count if any were installed
if [ $SKILLS_INSTALLED -gt 0 ]; then
  echo " - Claude Code skills: $SKILLS_INSTALLED" >&2
fi

# Show cursor rules only if they were installed
if [ $CURSOR_RULES_INSTALLED -gt 0 ]; then
  echo " - Cursor rules: $CURSOR_RULES_INSTALLED" >&2
fi

# Show copilot instructions only if they were installed
if [ $COPILOT_INSTRUCTIONS_INSTALLED -gt 0 ]; then
  echo " - Copilot instructions: $COPILOT_INSTRUCTIONS_INSTALLED" >&2
  echo " - Windsurf rules: $WINDSURF_RULES_INSTALLED" >&2  echo " - Cline rules: $CLINE_RULES_INSTALLED" >&2  echo " - AGENTS.md: $AGENTS_MD_INSTALLED" >&2
fi

# Show filter information if filters were used
if [ -n "$ONLY_CATEGORIES" ]; then
  echo " - AGENTS.md: $AGENTS_MD_INSTALLED" >&2
elif [ -n "$SKIP_CATEGORIES" ]; then
  echo " - Filter: --skip $SKIP_CATEGORIES" >&2
fi

if [ -n "$TOOLS" ]; then
  echo " - Tools: $TOOLS" >&2
fi

if [ -n "$INSTALLED_FILES" ]; then
  echo "\nInstalled files:" >&2
  for file in $INSTALLED_FILES; do
    echo " - $file" >&2
  done
  echo "\nTarget: $TARGET" >&2
  echo "\nManifest created: $MANIFEST_FILE" >&2
elif [ -n "$RECORDED_RELS" ]; then
  echo "All installed files are already up to date: $TARGET" >&2
else
  if [ "$DRY_RUN" = true ]; then
    exit 0
  fi
  echo "Warning: No files were installed" >&2
  exit 1
fi

exit 0

# --- Install AGENTS.md ---
# Install AGENTS.md only if agents tool is requested or no --tools filter is specified
agents_should_install=true

if [ -n "$TOOLS" ]; then
  # Check if agents tool is requested
  agents_requested=false
  for tool in $(echo "$TOOLS" | tr ',' ' '); do
    if [ "$tool" = "agents" ]; then
      agents_requested=true
      break
    fi
  done

  if [ "$agents_requested" = false ]; then
    agents_should_install=false
    echo "Skipping AGENTS.md installation (not requested via --tools)" >&2
  fi
fi

if [ "$agents_should_install" = true ]; then
  if [ -f "$SRC/AGENTS.md" ]; then
    relative_path="AGENTS.md"
    install_with_backup "$SRC/AGENTS.md" "$TARGET/AGENTS.md" "agents" "$relative_path"
  fi
fi

# --- Install Windsurf rules ---
# Install Windsurf rules only if windsurf tool is requested or no --tools filter is specified
windsurf_should_install=true

if [ -n "$TOOLS" ]; then
  # Check if windsurf tool is requested
  windsurf_requested=false
  for tool in $(echo "$TOOLS" | tr ',' ' '); do
    if [ "$tool" = "windsurf" ]; then
      windsurf_requested=true
      break
    fi
  done

  if [ "$windsurf_requested" = false ]; then
    windsurf_should_install=false
    echo "Skipping Windsurf rules installation (not requested via --tools)" >&2
  fi
fi

if [ "$windsurf_should_install" = true ]; then
  if [ -d "$SRC/.windsurfrules" ]; then
    # Copy all .md files from .windsurfrules directory
    while IFS= read -r rule_file; do
      if [ -f "$rule_file" ]; then
        # Extract relative path
        relative_path=".windsurfrules/$(basename "$rule_file")"
        install_with_backup "$rule_file" "$TARGET/.windsurfrules/$(basename "$rule_file")" "windsurf" "$relative_path"
      fi
    done < <(find "$SRC/.windsurfrules" -name "*.md" -type f)
  fi
fi

# --- Install Cline rules ---
# Install Cline rules only if cline tool is requested or no --tools filter is specified
cline_should_install=true

if [ -n "$TOOLS" ]; then
  # Check if cline tool is requested
  cline_requested=false
  for tool in $(echo "$TOOLS" | tr ',' ' '); do
    if [ "$tool" = "cline" ]; then
      cline_requested=true
      break
    fi
  done

  if [ "$cline_requested" = false ]; then
    cline_should_install=false
    echo "Skipping Cline rules installation (not requested via --tools)" >&2
  fi
fi

if [ "$cline_should_install" = true ]; then
  if [ -d "$SRC/.clinerules" ]; then
    # Copy all .clinerules files from .clinerules directory
    while IFS= read -r rule_file; do
      if [ -f "$rule_file" ]; then
        # Extract relative path
        relative_path=".clinerules/$(basename "$rule_file")"
        install_with_backup "$rule_file" "$TARGET/.clinerules/$(basename "$rule_file")" "cline" "$relative_path"
      fi
    done < <(find "$SRC/.clinerules" -name "*.clinerules" -type f)
  fi
fi
