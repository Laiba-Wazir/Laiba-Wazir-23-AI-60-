#!/bin/bash

# ============================================================
#  workspace_manager.sh  –  User Workspace Manager
#  Sysadmin tool for managing shared lab machine workspaces
# ============================================================

BASE_DIR="/home/lab_users"
ARCHIVE_DIR="/archives"
ADMIN_USER="$(whoami)"
LOG_FILE="/tmp/workspace_manager.log"

# ── Colour codes ──────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"; }

print_banner() {
    clear
    echo -e "${CYAN}${BOLD}"
    echo "╔══════════════════════════════════════════════════╗"
    echo "║         USER WORKSPACE MANAGER  v1.0            ║"
    echo "║         Shared Lab Machine Administration        ║"
    echo "╚══════════════════════════════════════════════════╝"
    echo -e "${RESET}"
}

print_menu() {
    echo -e "${BOLD}  Main Menu${RESET}"
    echo "  ──────────────────────────────────────────────"
    echo -e "  ${YELLOW}1.${RESET}  Create new user workspace"
    echo -e "  ${YELLOW}2.${RESET}  Set disk quota for workspace"
    echo -e "  ${YELLOW}3.${RESET}  Search for file by name/extension"
    echo -e "  ${YELLOW}4.${RESET}  Archive inactive workspaces"
    echo -e "  ${YELLOW}5.${RESET}  Exit"
    echo "  ──────────────────────────────────────────────"
    echo -ne "  ${BOLD}Enter choice [1-5]:${RESET} "
}

# ── Option 1 ─ Create new user workspace ─────────────────
create_workspace() {
    echo -e "\n${CYAN}── Create New User Workspace ──────────────────────${RESET}"
    echo -ne "  Enter username: "
    read -r username

    # Validate username (alphanumeric + underscore only)
    if [[ ! "$username" =~ ^[a-zA-Z0-9_]+$ ]]; then
        echo -e "${RED}  ✗ Invalid username. Use letters, numbers, underscores only.${RESET}"
        log "CREATE FAILED: invalid username '$username'"
        return 1
    fi

    WORKSPACE="$BASE_DIR/$username"

    if [ -d "$WORKSPACE" ]; then
        echo -e "${YELLOW}  ⚠ Workspace for '$username' already exists at $WORKSPACE${RESET}"
        log "CREATE SKIPPED: workspace '$WORKSPACE' already exists"
        return 1
    fi

    echo -e "  Creating workspace at ${BOLD}$WORKSPACE${RESET} ..."

    # Create base directory and subdirectories
    mkdir -p "$WORKSPACE"/{docs,code,shared}

    # Set ownership (if user exists on system; else keep current owner)
    if id "$username" &>/dev/null; then
        chown -R "$username":"$username" "$WORKSPACE"
        echo -e "  ${GREEN}✓${RESET} Ownership set to $username:$username"
    else
        echo -e "  ${YELLOW}⚠ System user '$username' not found – ownership kept as $ADMIN_USER${RESET}"
    fi

    # Permissions:
    #   700  → owner (user) has rwx; group/others have none
    #   The admin (running this script as root/sudo) can always access.
    chmod 700 "$WORKSPACE"
    chmod 700 "$WORKSPACE"/{docs,code}
    # shared/ is readable/writable by group (lab group can share files)
    chmod 770 "$WORKSPACE/shared"

    echo -e "  ${GREEN}✓${RESET} Permissions applied (700 on docs/code, 770 on shared)"
    echo -e "  ${GREEN}✓${RESET} Workspace created successfully:"
    echo -e "       ${BOLD}$WORKSPACE/${RESET}"
    echo -e "         ├── docs/"
    echo -e "         ├── code/"
    echo -e "         └── shared/"

    log "CREATE OK: workspace '$WORKSPACE' created by $ADMIN_USER"
}

# ── Option 2 ─ Disk quota check / warning ────────────────
check_quota() {
    echo -e "\n${CYAN}── Disk Quota Check ───────────────────────────────${RESET}"
    echo -ne "  Enter username: "
    read -r username

    WORKSPACE="$BASE_DIR/$username"

    if [ ! -d "$WORKSPACE" ]; then
        echo -e "${RED}  ✗ Workspace '$WORKSPACE' does not exist.${RESET}"
        log "QUOTA FAILED: no workspace for '$username'"
        return 1
    fi

    # Get size in KB then convert
    SIZE_KB=$(du -sk "$WORKSPACE" 2>/dev/null | awk '{print $1}')
    SIZE_MB=$(echo "scale=2; $SIZE_KB / 1024" | bc)
    SIZE_HUMAN=$(du -sh "$WORKSPACE" 2>/dev/null | awk '{print $1}')
    QUOTA_MB=100

    echo -e "\n  User       : ${BOLD}$username${RESET}"
    echo -e "  Workspace  : $WORKSPACE"
    echo -e "  Used       : ${BOLD}${SIZE_HUMAN}B${RESET}  (${SIZE_MB} MB)"
    echo -e "  Quota Limit: ${BOLD}${QUOTA_MB} MB${RESET}"

    # Compare using awk for float comparison
    OVER=$(awk -v used="$SIZE_MB" -v limit="$QUOTA_MB" 'BEGIN{print (used > limit) ? "yes" : "no"}')

    if [ "$OVER" = "yes" ]; then
        PCTOVER=$(awk -v used="$SIZE_MB" -v limit="$QUOTA_MB" \
                      'BEGIN{printf "%.0f", ((used - limit) / limit) * 100}')
        echo -e "\n  ${RED}${BOLD}⚠  QUOTA WARNING!${RESET}"
        echo -e "  ${RED}Workspace is ${PCTOVER}% over the ${QUOTA_MB} MB limit.${RESET}"
        echo -e "  ${YELLOW}Action required: remove unneeded files or request a quota increase.${RESET}"
        log "QUOTA WARN: '$username' using ${SIZE_MB}MB (>${QUOTA_MB}MB limit)"
    else
        REMAINING=$(awk -v used="$SIZE_MB" -v limit="$QUOTA_MB" \
                        'BEGIN{printf "%.2f", limit - used}')
        PCT=$(awk -v used="$SIZE_MB" -v limit="$QUOTA_MB" \
                  'BEGIN{printf "%.0f", (used / limit) * 100}')
        echo -e "\n  ${GREEN}✓ Within quota.${RESET} ${PCT}% used — ${REMAINING} MB remaining."
        log "QUOTA OK: '$username' using ${SIZE_MB}MB"
    fi
}

# ── Option 3 ─ Search files ───────────────────────────────
search_files() {
    echo -e "\n${CYAN}── Search Files in All Workspaces ─────────────────${RESET}"

    if [ ! -d "$BASE_DIR" ]; then
        echo -e "${RED}  ✗ Base directory $BASE_DIR does not exist.${RESET}"
        return 1
    fi

    echo -ne "  Enter filename or extension (e.g. report.txt or *.py): "
    read -r pattern

    if [ -z "$pattern" ]; then
        echo -e "${RED}  ✗ No pattern entered.${RESET}"
        return 1
    fi

    echo -e "\n  Searching in ${BOLD}$BASE_DIR${RESET} for: ${YELLOW}$pattern${RESET}\n"

    FOUND=0

    # Use find; handle both plain names and glob patterns (*.ext)
    while IFS= read -r -d '' filepath; do
        SIZE=$(du -sh "$filepath" 2>/dev/null | awk '{print $1}')
        MTIME=$(stat -c '%y' "$filepath" 2>/dev/null | cut -d'.' -f1)
        printf "  ${GREEN}%-55s${RESET}  Size: ${BOLD}%5sB${RESET}  Modified: %s\n" \
               "$filepath" "$SIZE" "$MTIME"
        FOUND=$((FOUND + 1))
    done < <(find "$BASE_DIR" -name "$pattern" -print0 2>/dev/null)

    echo ""
    if [ "$FOUND" -eq 0 ]; then
        echo -e "  ${YELLOW}No files matching '${pattern}' found.${RESET}"
        log "SEARCH: pattern '$pattern' → 0 results"
    else
        echo -e "  ${GREEN}✓ Found ${BOLD}$FOUND${RESET}${GREEN} file(s).${RESET}"
        log "SEARCH: pattern '$pattern' → $FOUND results"
    fi
}

# ── Option 4 ─ Archive inactive workspaces ────────────────
archive_inactive() {
    echo -e "\n${CYAN}── Archive Inactive Workspaces ────────────────────${RESET}"
    echo -e "  Scanning for workspaces not modified in ${BOLD}60+ days${RESET}...\n"

    if [ ! -d "$BASE_DIR" ]; then
        echo -e "${RED}  ✗ Base directory $BASE_DIR does not exist.${RESET}"
        return 1
    fi

    # Collect inactive workspaces
    INACTIVE=()
    while IFS= read -r -d '' dir; do
        INACTIVE+=("$dir")
    done < <(find "$BASE_DIR" -mindepth 1 -maxdepth 1 -type d \
                  -not -newer /tmp -mtime +60 -print0 2>/dev/null)

    # Alternative: check each workspace manually for broader compatibility
    if [ ${#INACTIVE[@]} -eq 0 ]; then
        for dir in "$BASE_DIR"/*/; do
            [ -d "$dir" ] || continue
            DAYS=$(( ( $(date +%s) - $(stat -c %Y "$dir") ) / 86400 ))
            if [ "$DAYS" -ge 60 ]; then
                INACTIVE+=("${dir%/}")
            fi
        done
    fi

    if [ ${#INACTIVE[@]} -eq 0 ]; then
        echo -e "  ${GREEN}✓ No inactive workspaces found (all active within 60 days).${RESET}"
        log "ARCHIVE: no inactive workspaces found"
        return 0
    fi

    echo -e "  ${YELLOW}Found ${#INACTIVE[@]} inactive workspace(s):${RESET}\n"
    for dir in "${INACTIVE[@]}"; do
        UNAME=$(basename "$dir")
        DAYS=$(( ( $(date +%s) - $(stat -c %Y "$dir") ) / 86400 ))
        echo -e "   • ${BOLD}$UNAME${RESET}  (last modified ~${DAYS} days ago)"
    done

    echo ""
    mkdir -p "$ARCHIVE_DIR"

    for dir in "${INACTIVE[@]}"; do
        UNAME=$(basename "$dir")
        ARCHIVE_PATH="$ARCHIVE_DIR/${UNAME}_archive.tar.gz"

        echo -e "  ${CYAN}── Archiving: $UNAME ───────────────────${RESET}"

        # Create tar archive
        tar -czf "$ARCHIVE_PATH" -C "$BASE_DIR" "$UNAME" 2>/dev/null
        if [ $? -eq 0 ]; then
            ASIZE=$(du -sh "$ARCHIVE_PATH" | awk '{print $1}')
            echo -e "  ${GREEN}✓${RESET} Archive created: ${BOLD}$ARCHIVE_PATH${RESET}  (${ASIZE}B)"
            log "ARCHIVE OK: '$UNAME' → $ARCHIVE_PATH"
        else
            echo -e "  ${RED}✗ Failed to create archive for '$UNAME'. Skipping deletion.${RESET}"
            log "ARCHIVE FAIL: '$UNAME'"
            continue
        fi

        echo -ne "  Delete original workspace ${BOLD}$dir${RESET}? [y/N]: "
        read -r confirm
        if [[ "$confirm" =~ ^[Yy]$ ]]; then
            rm -rf "$dir"
            echo -e "  ${GREEN}✓${RESET} Original workspace deleted."
            log "ARCHIVE DELETE: '$dir' removed"
        else
            echo -e "  ${YELLOW}⚠ Original workspace kept.${RESET}"
            log "ARCHIVE KEEP: '$dir' retained"
        fi
        echo ""
    done

    echo -e "  ${GREEN}✓ Archive operation complete.${RESET}"
}

# ── Main loop ─────────────────────────────────────────────
main() {
    # Ensure base dir exists (no-op on real system; useful for demo)
    mkdir -p "$BASE_DIR" 2>/dev/null

    while true; do
        print_banner
        print_menu
        read -r choice

        case "$choice" in
            1) create_workspace ;;
            2) check_quota      ;;
            3) search_files     ;;
            4) archive_inactive ;;
            5)
               echo -e "\n  ${GREEN}Goodbye. Session logged to $LOG_FILE${RESET}\n"
               log "EXIT: session ended"
               exit 0
               ;;
            *)
               echo -e "\n  ${RED}✗ Invalid option. Please enter 1–5.${RESET}"
               ;;
        esac

        echo -ne "\n  ${BOLD}Press Enter to return to menu...${RESET}"
        read -r
    done
}

main "$@"
