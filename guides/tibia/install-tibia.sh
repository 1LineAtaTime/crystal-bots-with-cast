#!/bin/bash
# ============================================================
#  Dad's MMO Lab — Tibia (Crystal Bots + Cast) Server Installer
#  Powered by Crystal Server (zimbadev) + a bot-player & cast system
#
#  https://github.com/DadsMmoLab/dads-mmo-lab
#
#  Version: 2.0.0 (Crystal; replaces the 1.x Canary install)
#
#  Usage:
#    chmod +x install-tibia.sh
#    ./install-tibia.sh
#
#  What this does:
#    1. Installs deps (MariaDB, PHP) — runs natively, NO Docker
#    2. Downloads the prebuilt server (or compiles from source)
#    3. Initializes a private database (bots, hunts, market, houses)
#    4. Optionally sets up the MyAAC website (account creation + cast)
#    5. Sets up the Gaming Mode launcher
#
#  Powered by:
#    crystal-bots-with-cast — a fork of zimbadev/crystalserver
#    github.com/1LineAtaTime/crystal-bots-with-cast
#    (upstream up to commit 05f51a5a0; bot players + cast added)
#
#  This is a LOCAL/personal server: ~500 AI "bot players" populate
#  the world, you play with/against them, and you can spectate any
#  character (bots included) via the built-in cast viewer. No Docker,
#  no Proton — the server runs natively on Linux.
# ============================================================

INSTALLER_VERSION="2.0.0"

set -o pipefail

RST='\033[0m'; BOLD='\033[1m'; DIM='\033[2m'
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; WHITE='\033[1;37m'; CYAN='\033[0;36m'

TB='\033[0;36m'
TBB='\033[1;36m'

print_header() {
    clear
    echo ""
    echo -e "${TB}╔══════════════════════════════════════════════════╗${RST}"
    echo -e "${TB}║${WHITE}${BOLD}         🛡️  DAD'S MMO LAB                        ${RST}${TB}║${RST}"
    echo -e "${TB}║${WHITE}         Tibia (Crystal Bots) Installer v${INSTALLER_VERSION}    ${RST}${TB}║${RST}"
    echo -e "${TB}║${BLUE}         Crystal + Bot Players + Cast             ${RST}${TB}║${RST}"
    echo -e "${TB}╚══════════════════════════════════════════════════╝${RST}"
    echo ""
}

print_step() {
    echo ""
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "${WHITE}${BOLD} $1${RST}"
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
}

print_success() { echo -e "${GREEN}✅ $1${RST}"; }
print_warning() { echo -e "${YELLOW}⚠️  $1${RST}"; }
print_error()   { echo -e "${RED}❌ $1${RST}"; }
print_info()    { echo -e "${BLUE}ℹ️  $1${RST}"; }

ask_yes_no() {
    while true; do
        printf "${WHITE}$1 (y/n): ${RST}"
        read -r answer
        case $answer in
            [Yy]*) return 0 ;;
            [Nn]*) return 1 ;;
            *) echo "Please answer y or n." ;;
        esac
    done
}

# ─────────────────────────────────────────
# CONFIG
# ─────────────────────────────────────────
SERVER_DIR="$HOME/tibia-crystal-server"
DB_DIR="$SERVER_DIR/mariadb-data"
# Same ports as the 1.x Canary install this replaces: the client, the Steam entry and the
# website keep working at the same address.
DB_PORT="33066"
DB_NAME="crystal"
DB_USER="crystal"
DB_PASS="crystal"
WEB_DIR="$SERVER_DIR/myaac"
WEB_PORT="80"
LOGIN_PORT="7171"
GAME_PORT="7172"
STATUS_PORT="7173"
LOGFILE="/tmp/tibia-launch.log"
LAUNCHER="$HOME/tibia-launcher.sh"
# The 1.x Canary install (replaced by this one).
OLD_SERVER_DIR="$HOME/tibia-canary-server"
OLD_LAUNCHER="$HOME/tibia-canary-launcher.sh"

# Our public fork (zimbadev/crystalserver + bots). Crystal keeps its world map in git
# (data-global/world/world.otbm), so there is no separate map download.
REPO="https://github.com/1LineAtaTime/crystal-bots-with-cast"
RELEASE_TAG="v2026.12.18"
RELEASE="$REPO/releases/download/$RELEASE_TAG"
FORK_COMMIT="05f51a5a0b60eb7d538db54d72f54df2d6a961e7"
UPSTREAM="https://github.com/zimbadev/crystalserver"

# CrystalOTC (the game client, protocol 15.30). CrystalOTC has no Linux release (upstream
# publishes a Windows build only): on the Deck it runs through Proton/Wine; option 2 compiles
# it natively instead; option 3 skips it (OTClient Redemption has native Linux builds).
CLIENT_DIR="$SERVER_DIR/crystalotc"
CRYSTALOTC_ZIP_URL="https://github.com/zimbadev/CrystalOTC/releases/download/latest/CrystalOTC-windows.zip"
CRYSTALOTC_GIT="https://github.com/zimbadev/CrystalOTC.git"
# Client assets (data/things/1530 + 1530_mapview, the minimap palette): not in the client
# repo because of their size. The CrystalOTC README links this archive (Google Drive).
THINGS_GDRIVE_ID="1pKOYzTEn9D6dOEB4FDd3gZQt7CyRQ9F1"
CLIENT_PROTOCOL="1530"

INSTALL_WEB="yes"      # set by show_summary
BUILD_MODE="prebuilt"  # set by show_summary

# ─────────────────────────────────────────
# SYSTEM CHECK
# ─────────────────────────────────────────
check_system() {
    print_step "Checking System"
    [[ "$OSTYPE" != "linux-gnu"* ]] && { print_error "Linux required."; exit 1; }
    print_success "Linux detected"

    AVAILABLE_GB=$(df -BG "$HOME" 2>/dev/null | awk 'NR==2 {print $4}' | sed 's/G//' | tr -d ' ')
    if [ -n "$AVAILABLE_GB" ] && [ "$AVAILABLE_GB" -lt 15 ] 2>/dev/null; then
        print_error "Need at least 15GB free. Have ${AVAILABLE_GB}GB."
        exit 1
    fi
    print_success "Disk space OK (${AVAILABLE_GB:-unknown}GB available)"

    if ! ping -c 1 github.com &>/dev/null; then
        print_error "No internet connection."
        exit 1
    fi
    print_success "Internet OK"
}

# ─────────────────────────────────────────
# PACMAN HELPER (SteamOS read-only aware)
# ─────────────────────────────────────────
pac_install() {
    sudo steamos-readonly disable 2>/dev/null || true
    sudo pacman -Sy --noconfirm --needed "$@"
    sudo steamos-readonly enable 2>/dev/null || true
}

# ─────────────────────────────────────────
# SUMMARY & CHOICES
# ─────────────────────────────────────────
show_summary() {
    print_header
    print_step "STEP 1/5 — Summary"
    echo ""
    echo -e "  ${WHITE}This will install a local Tibia (Crystal) server with bots into:${RST}"
    echo -e "    ${CYAN}$SERVER_DIR${RST}"
    echo ""
    echo -e "  ${WHITE}Base:${RST}   zimbadev/crystalserver @ ${DIM}${FORK_COMMIT:0:10}${RST} + bot players + cast"
    if [ -d "$OLD_SERVER_DIR" ] || [ -f "$OLD_LAUNCHER" ]; then
        echo -e "  ${YELLOW}Found the old Canary install ($OLD_SERVER_DIR): it uses the same ports.${RST}"
        echo -e "  ${YELLOW}It is stopped, and its launcher replaced; its folder is kept unless you remove it.${RST}"
    fi
    echo -e "  ${WHITE}DB:${RST}     private MariaDB on 127.0.0.1:${DB_PORT} (no system DB touched)"
    echo ""
    echo -e "  ${WHITE}How do you want to install the server?${RST}"
    echo -e "    ${WHITE}1)${RST} Prebuilt release binaries — fast (recommended)"
    echo -e "    ${WHITE}2)${RST} Compile: official Crystal @ ${DIM}${FORK_COMMIT:0:10}${RST} + our patch (~30-60 min)"
    echo -e "    ${WHITE}3)${RST} Compile: directly from our public fork (~30-60 min)"
    printf "${WHITE}Choice [1/2/3] (1): ${RST}"; read -r sm
    case "$sm" in
        2) BUILD_MODE="patch" ;;
        3) BUILD_MODE="fork" ;;
        *) BUILD_MODE="prebuilt" ;;
    esac
    echo ""
    if ask_yes_no "Install the MyAAC website too (account creation + web)?"; then
        INSTALL_WEB="yes"
    else
        INSTALL_WEB="no"
    fi
    echo ""
    print_info "Build mode: $BUILD_MODE   |   Website: $INSTALL_WEB"
    if ! ask_yes_no "Proceed?"; then
        print_warning "Cancelled."; exit 0
    fi
}

# ─────────────────────────────────────────
# DEPENDENCIES
# ─────────────────────────────────────────
install_deps() {
    print_step "STEP 2/5 — Installing Dependencies"
    local pkgs=(mariadb wget unzip curl)
    [ "$INSTALL_WEB" = "yes" ] && pkgs+=(php php-gd composer)
    [ "$BUILD_MODE" != "prebuilt" ] && pkgs+=(git cmake ninja base-devel)
    print_info "Installing: ${pkgs[*]}"
    pac_install "${pkgs[@]}" || { print_error "Dependency install failed."; exit 1; }
    print_success "Dependencies installed"
}

# Build crystalserver from a prepared source tree ($1) with vcpkg, then place the
# binaries + datapack/schema/dumps/config into the server dir.
build_from_src() {
    print_warning "Building from source — this can take 30-60 minutes."
    print_info "Requires the vcpkg toolchain (VCPKG_ROOT; see upstream's linux_installer.sh)."
    ( cd "$1" && cmake --preset linux-release -DTOGGLE_BIN_FOLDER=ON && cmake --build build/linux-release -j"$(nproc)" ) \
        || { print_error "build failed — see upstream Crystal's build docs for prerequisites"; exit 1; }
    cp "$1/build/linux-release/bin/crystalserver"    "$SERVER_DIR/crystalserver"
    cp "$1/build/linux-release/bin/libbot_engine.so" "$SERVER_DIR/libbot_engine.so"
    cp -rn "$1/." "$SERVER_DIR/"   # datapack + world map, schema.sql, database/bots, config.lua.dist
    chmod +x "$SERVER_DIR/crystalserver"
}

# ─────────────────────────────────────────
# SERVER — three install methods (chosen in the summary):
#   prebuilt : download the compiled release binaries + runtime data (fast)
#   patch    : official Crystal Server @ fork commit + our patch, then compile
#   fork     : clone our public fork, then compile
# ─────────────────────────────────────────
install_server() {
    print_step "STEP 3/5 — Installing the Server"
    mkdir -p "$SERVER_DIR"

    case "$BUILD_MODE" in
        prebuilt)
            print_info "Downloading prebuilt binaries + runtime data from the release..."
            wget -q --show-progress -O "$SERVER_DIR/crystalserver"    "$RELEASE/crystalserver"    || { print_error "download failed"; exit 1; }
            wget -q --show-progress -O "$SERVER_DIR/libbot_engine.so" "$RELEASE/libbot_engine.so" || { print_error "download failed"; exit 1; }
            wget -q --show-progress -O "$SERVER_DIR/runtime.tar.gz"   "$RELEASE/crystal-bots-runtime-$RELEASE_TAG.tar.gz" || { print_error "download failed"; exit 1; }
            tar -xzf "$SERVER_DIR/runtime.tar.gz" -C "$SERVER_DIR" && rm -f "$SERVER_DIR/runtime.tar.gz"
            chmod +x "$SERVER_DIR/crystalserver"
            print_success "Prebuilt server installed"
            ;;
        patch)
            # Legitimacy path: official Crystal Server at the exact fork commit + our patch.
            print_info "Cloning official Crystal Server @ ${FORK_COMMIT:0:10} ..."
            git clone "$UPSTREAM.git" "$SERVER_DIR/src" || { print_error "clone failed"; exit 1; }
            git -C "$SERVER_DIR/src" checkout "$FORK_COMMIT" || { print_error "checkout failed"; exit 1; }
            print_info "Applying the crystal-bots patch..."
            wget -q -O "$SERVER_DIR/crystal-bots.patch" "$RELEASE/crystal-bots-$RELEASE_TAG.patch" || { print_error "patch download failed"; exit 1; }
            git -C "$SERVER_DIR/src" -c core.autocrlf=false apply --binary "$SERVER_DIR/crystal-bots.patch" || { print_error "patch failed to apply"; exit 1; }
            build_from_src "$SERVER_DIR/src"
            print_success "Built from official Crystal Server + patch"
            ;;
        fork)
            # Compile straight from our public fork (pinned to the release tag).
            print_info "Cloning our public fork ($RELEASE_TAG)..."
            git clone --depth 1 --branch "$RELEASE_TAG" "$REPO.git" "$SERVER_DIR/src" || { print_error "clone failed"; exit 1; }
            build_from_src "$SERVER_DIR/src"
            print_success "Built from the public fork"
            ;;
    esac

    # The world map ships with the datapack (data-global/world/world.otbm).
    [ -f "$SERVER_DIR/data-global/world/world.otbm" ] || print_warning "data-global/world/world.otbm is missing — re-run the install"

    # config.lua from the shipped template.
    [ -f "$SERVER_DIR/config.lua" ] || cp "$SERVER_DIR/config.lua.dist" "$SERVER_DIR/config.lua"
    sed -i "s|^mysqlHost = .*|mysqlHost = \"127.0.0.1\"|"   "$SERVER_DIR/config.lua"
    sed -i "s|^mysqlPort = .*|mysqlPort = $DB_PORT|"        "$SERVER_DIR/config.lua"
    sed -i "s|^mysqlUser = .*|mysqlUser = \"$DB_USER\"|"    "$SERVER_DIR/config.lua"
    sed -i "s|^mysqlPass = .*|mysqlPass = \"$DB_PASS\"|"    "$SERVER_DIR/config.lua"
    sed -i "s|^mysqlDatabase = .*|mysqlDatabase = \"$DB_NAME\"|" "$SERVER_DIR/config.lua"
    sed -i "s|^ip = .*|ip = \"127.0.0.1\"|"                "$SERVER_DIR/config.lua"
    sed -i "s|^loginProtocolPort = .*|loginProtocolPort = $LOGIN_PORT|" "$SERVER_DIR/config.lua"
    print_success "config.lua written"
}

# ─────────────────────────────────────────
# DATABASE (private MariaDB datadir on 127.0.0.1:33066)
# ─────────────────────────────────────────
db_start() {
    [ -d "$DB_DIR/mysql" ] || mariadb-install-db --datadir="$DB_DIR" --auth-root-authentication-method=normal >/dev/null 2>&1
    mariadbd --datadir="$DB_DIR" --port="$DB_PORT" --socket="$DB_DIR/mysql.sock" \
             --skip-grant-tables --pid-file="$DB_DIR/mysqld.pid" >/dev/null 2>&1 &
    for _ in $(seq 1 30); do
        mysqladmin --socket="$DB_DIR/mysql.sock" ping >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}
db_stop() {
    mysqladmin --socket="$DB_DIR/mysql.sock" shutdown 2>/dev/null || \
        { [ -f "$DB_DIR/mysqld.pid" ] && kill "$(cat "$DB_DIR/mysqld.pid")" 2>/dev/null; }
}

init_database() {
    print_step "STEP 4/5 — Initializing the Database"
    mkdir -p "$DB_DIR"
    db_start || { print_error "MariaDB failed to start"; exit 1; }

    local m="mysql --socket=$DB_DIR/mysql.sock"
    if $m -e "USE \`$DB_NAME\`; SHOW TABLES LIKE 'server_config';" 2>/dev/null | grep -q server_config; then
        print_info "Database already initialized — skipping import."
    else
        print_info "Creating database + user..."
        $m -e "DROP DATABASE IF EXISTS \`$DB_NAME\`; CREATE DATABASE \`$DB_NAME\` DEFAULT CHARSET=utf8mb3;"
        $m -e "FLUSH PRIVILEGES; CREATE USER IF NOT EXISTS '$DB_USER'@'127.0.0.1' IDENTIFIED BY '$DB_PASS'; GRANT ALL ON \`$DB_NAME\`.* TO '$DB_USER'@'127.0.0.1'; FLUSH PRIVILEGES;"
        print_info "Importing schema + bot data (this takes a moment)..."
        $m "$DB_NAME" < "$SERVER_DIR/schema.sql"
        # database/bots/import.sh imports database/bots/crystal_bots.sql (all bot data, one file).
        DB_HOST=127.0.0.1 DB_PORT="$DB_PORT" DB_USER=root DB_PASS= DB_NAME="$DB_NAME" \
            bash "$SERVER_DIR/database/bots/import.sh" >/dev/null || { print_error "bot data import failed"; exit 1; }
        # (crystal_bots.sql ends with the id-range bump: accounts 65001, players 66100)
        print_success "Database ready (admin login: @god / god12345)"
    fi
    # Crystal takes the game/status ports and the address from the worlds row (not config.lua).
    $m "$DB_NAME" -e "UPDATE worlds SET ip='127.0.0.1', port=$GAME_PORT, port_status=$STATUS_PORT WHERE id=1;"
    db_stop
}

# ─────────────────────────────────────────
# WEBSITE (MyAAC via PHP's built-in server)
# ─────────────────────────────────────────
setup_web() {
    [ "$INSTALL_WEB" = "yes" ] || { print_info "Skipping website."; return 0; }
    print_step "Setting Up the Website (MyAAC)"
    if [ ! -d "$WEB_DIR" ]; then
        git clone --depth 1 https://github.com/slawkens/myaac.git "$WEB_DIR" || { print_warning "MyAAC clone failed — skipping website"; INSTALL_WEB="no"; return 0; }
        ( cd "$WEB_DIR" && composer install --no-dev --no-interaction --optimize-autoloader ) || print_warning "composer install had issues"
    fi
    # Drop in our cast-aware login.php (intercepts @cast; normal accounts log in as usual).
    [ -f "$SERVER_DIR/deployment/web/login.php" ] && cp "$SERVER_DIR/deployment/web/login.php" "$WEB_DIR/login.php"
    cat > "$WEB_DIR/config.local.php" <<PHP
<?php
\$config['installed'] = true;
\$config['server_path'] = '$SERVER_DIR/';
\$config['database_host'] = '127.0.0.1';
\$config['database_port'] = $DB_PORT;
\$config['database_user'] = '$DB_USER';
\$config['database_password'] = '$DB_PASS';
\$config['database_name'] = '$DB_NAME';
\$config['database_auto_migrate'] = true;
\$config['sql_port'] = $DB_PORT;
PHP
    print_success "Website ready (served at http://127.0.0.1:$WEB_PORT when running)"
}

# ─────────────────────────────────────────
# CLIENT (CrystalOTC, protocol 15.30) + data/things assets + init.lua
#   1) Windows build (upstream's only prebuilt) run through Proton (Steam) or Wine
#   2) compile CrystalOTC natively (Linux, vcpkg, ~30-60 min)
#   3) skip
# ─────────────────────────────────────────
gdrive_download() {   # $1 = Google Drive file id, $2 = output file
    curl -fL --retry 3 -o "$2" \
        "https://drive.usercontent.google.com/download?id=$1&export=download&confirm=t" \
        && [ "$(head -c 2 "$2" | od -An -c | tr -d ' ')" != "<!" ]
}

setup_client() {
    print_step "Installing the Game Client (CrystalOTC)"
    echo -e "  How do you want to run ${CYAN}CrystalOTC${RST}?"
    echo -e "    ${WHITE}1)${RST} Upstream Windows build through Proton/Wine (fast, recommended on the Deck)"
    echo -e "    ${WHITE}2)${RST} Compile it natively for Linux (~30-60 min)"
    echo -e "    ${WHITE}3)${RST} Skip (I'll connect my own client to 127.0.0.1, e.g. OTClient Redemption)"
    printf "${WHITE}Choice [1/2/3] (1): ${RST}"; read -r c
    case "$c" in
        3) print_info "Skipped the client."; return 0 ;;
        2)
            pac_install git cmake ninja base-devel
            git clone --depth 1 "$CRYSTALOTC_GIT" "$CLIENT_DIR/src" || { print_warning "clone failed — skipping the client"; return 0; }
            ( cd "$CLIENT_DIR/src" && cmake --preset linux-release && cmake --build --preset linux-release -j"$(nproc)" ) \
                || { print_warning "CrystalOTC build failed — see its README (Building: Linux)"; return 0; }
            cp -r "$CLIENT_DIR/src/"{init.lua,data,modules,mods} "$CLIENT_DIR/" 2>/dev/null
            find "$CLIENT_DIR/src" -maxdepth 4 -type f -name 'CrystalOTC*' -perm -u+x -exec cp {} "$CLIENT_DIR/CrystalOTC" \; -quit
            cat > "$CLIENT_DIR/run-client.sh" <<'RUN'
#!/bin/bash
cd "$(dirname "$0")" && exec ./CrystalOTC
RUN
            ;;
        *)
            print_info "Downloading CrystalOTC (Windows build)..."
            mkdir -p "$CLIENT_DIR"
            wget -q --show-progress -O /tmp/crystalotc.zip "$CRYSTALOTC_ZIP_URL" \
                && unzip -oq /tmp/crystalotc.zip -d "$CLIENT_DIR" && rm -f /tmp/crystalotc.zip \
                || { print_warning "CrystalOTC download failed — get it from github.com/zimbadev/CrystalOTC/releases"; return 0; }
            # The zip may hold one top folder: flatten it.
            local top; top=$(find "$CLIENT_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)
            if [ ! -f "$CLIENT_DIR/init.lua" ] && [ -n "$top" ] && [ -f "$top/init.lua" ]; then
                cp -r "$top/." "$CLIENT_DIR/" && rm -rf "$top"
            fi
            command -v wine >/dev/null || pac_install wine
            cat > "$CLIENT_DIR/run-client.sh" <<'RUN'
#!/bin/bash
# CrystalOTC is a Windows build: run it through Wine (Steam's Proton works too: add
# CrystalOTC.exe as a non-Steam game and force a Proton version).
cd "$(dirname "$0")" && exec wine ./CrystalOTC.exe
RUN
            ;;
    esac
    chmod +x "$CLIENT_DIR/run-client.sh"

    # Game assets: data/things/1530 (protobuf appearances + sprites) and 1530_mapview
    # (the Cyclopedia minimap palette). Not in the client repo; the CrystalOTC README links them.
    local things="$CLIENT_DIR/data/things"
    if [ ! -d "$things/1530" ]; then
        print_info "Downloading the client assets (data/things, a few hundred MB)..."
        if gdrive_download "$THINGS_GDRIVE_ID" /tmp/crystal-things.zip; then
            mkdir -p "$things" /tmp/crystal-things && unzip -oq /tmp/crystal-things.zip -d /tmp/crystal-things
            # The archive may be nested: copy every 1530* folder it holds.
            find /tmp/crystal-things -maxdepth 3 -type d -name '1530*' -exec cp -r {} "$things/" \;
            rm -rf /tmp/crystal-things /tmp/crystal-things.zip
        fi
        [ -d "$things/1530" ] && print_success "Assets placed in $things" \
            || print_warning "Asset download failed — get data/things from the CrystalOTC README and extract it into $things"
    fi
    # Sound effects: data/sounds/catalog-sound.json names a sounds-<hash>.dat that must sit next
    # to it. Without it the client plays no sound effects (everything else works).
    if [ -f "$CLIENT_DIR/data/sounds/catalog-sound.json" ] && ! ls "$CLIENT_DIR"/data/sounds/sounds-*.dat >/dev/null 2>&1; then
        print_warning "No sounds-*.dat in $CLIENT_DIR/data/sounds: copy it from a 15.30 client for sound effects."
    fi

    # init.lua: point the client at the local server (protocol 15.30). The block goes right
    # before init.lua's g_app.setName( line, after the client's own Servers_init, so it wins
    # (the same anchor the Windows launcher uses). CrystalOTC builds the login URL as
    # "<key host>:<port><path>": the key carries no port of its own.
    local init="$CLIENT_DIR/init.lua" block="/tmp/crystal-servers.lua"
    if [ "$INSTALL_WEB" = "yes" ]; then
        cat > "$block" <<INITLUA
-- ===== Dad's MMO Lab: local Crystal server (written by install-tibia.sh) =====
Servers_init = {
    ["http://127.0.0.1/login.php"] = { port = ${WEB_PORT}, protocol = ${CLIENT_PROTOCOL}, httpLogin = true, useAuthenticator = false }
}
Services = Services or {}
Services.status        = "http://127.0.0.1/login.php"
Services.websites      = "http://127.0.0.1/?subtopic=accountmanagement"
Services.createAccount = "http://127.0.0.1/clientcreateaccount.php"
-- ===== end =====
INITLUA
    else
        cat > "$block" <<INITLUA
-- ===== Dad's MMO Lab: local Crystal server (written by install-tibia.sh, direct login) =====
Servers_init = {
    ["127.0.0.1"] = { port = ${LOGIN_PORT}, protocol = ${CLIENT_PROTOCOL}, httpLogin = false, useAuthenticator = false }
}
-- ===== end =====
INITLUA
    fi
    if [ -f "$init" ] && ! grep -q "Dad's MMO Lab: local Crystal server" "$init"; then
        if grep -q '^g_app.setName(' "$init"; then
            awk -v blk="$block" '/^g_app.setName\(/ && !done { while ((getline l < blk) > 0) print l; print ""; done=1 } { print }' \
                "$init" > "$init.new" && mv "$init.new" "$init"
        else
            cat "$block" >> "$init"
            print_warning "init.lua has no g_app.setName( line: the server list was appended at the end"
        fi
    fi
    rm -f "$block"
    print_success "Client configured for 127.0.0.1 (protocol 15.30)"
}

# ─────────────────────────────────────────
# LAUNCHER
# ─────────────────────────────────────────
setup_launcher() {
    print_step "STEP 5/5 — Setting Up the Gaming Mode Launcher"
    cat > "$HOME/tibia-launcher.sh" << LAUNCHER
#!/bin/bash
# Dad's MMO Lab — Tibia (Crystal Bots) Launcher v${INSTALLER_VERSION}
export PATH="/usr/bin:/usr/local/bin:/bin:\$PATH"
unset LD_PRELOAD LD_LIBRARY_PATH
SERVER_DIR="${SERVER_DIR}"
DB_DIR="${DB_DIR}"
WEB_DIR="${WEB_DIR}"
CLIENT_DIR="${CLIENT_DIR}"
INSTALL_WEB="${INSTALL_WEB}"
LOGFILE="${LOGFILE}"
> "\$LOGFILE"

# Ordered teardown on exit: client, then web, then the game server (lets
# bots/players save), then the private database LAST (server writes through it).
cleanup() {
    [ -n "\$CLIENT_PID" ] && kill "\$CLIENT_PID" 2>/dev/null
    [ -n "\$WEB_PID" ] && kill "\$WEB_PID" 2>/dev/null
    [ -n "\$SERVER_PID" ] && kill "\$SERVER_PID" 2>/dev/null
    sleep 3
    mysqladmin --socket="\$DB_DIR/mysql.sock" shutdown 2>/dev/null || \
        { [ -f "\$DB_DIR/mysqld.pid" ] && kill "\$(cat "\$DB_DIR/mysqld.pid")" 2>/dev/null; }
}
trap cleanup EXIT INT TERM

echo "Starting private database..."
mariadbd --datadir="\$DB_DIR" --port=${DB_PORT} --socket="\$DB_DIR/mysql.sock" --pid-file="\$DB_DIR/mysqld.pid" >>"\$LOGFILE" 2>&1 &
for _ in \$(seq 1 30); do mysqladmin --socket="\$DB_DIR/mysql.sock" ping >/dev/null 2>&1 && break; sleep 1; done

if [ "\$INSTALL_WEB" = "yes" ] && [ -d "\$WEB_DIR" ]; then
    echo "Starting website on http://127.0.0.1:${WEB_PORT} ..."
    ( cd "\$WEB_DIR" && php -S 0.0.0.0:${WEB_PORT} router.php >>"\$LOGFILE" 2>&1 ) &
    WEB_PID=\$!
fi

echo "Starting Tibia server..."
cd "\$SERVER_DIR" || exit 1
./crystalserver >>"\$LOGFILE" 2>&1 &
SERVER_PID=\$!

echo "Waiting for the server to come online..."
for _ in \$(seq 1 120); do
    grep -q "\] is online!" "\$LOGFILE" 2>/dev/null && break
    sleep 2
done
echo ""
echo "  Tibia server is up. Admin login: @god / god12345 (change it)."
echo "  Spectate bots: log in as @cast (any password)."

if [ -x "\$CLIENT_DIR/run-client.sh" ]; then
    echo "  Launching CrystalOTC..."
    ( cd "\$CLIENT_DIR" && ./run-client.sh >>"\$LOGFILE" 2>&1 ) &
    CLIENT_PID=\$!
    wait \$CLIENT_PID   # close the client -> the trap stops the server + db
else
    echo "  No client installed here. Connect with CrystalOTC to 127.0.0.1 (protocol 15.30)."
    echo "  Close this window to stop the server."
    wait \$SERVER_PID
fi
LAUNCHER
    chmod +x "$HOME/tibia-launcher.sh"
    print_success "Launcher created: ~/tibia-launcher.sh"
    # Replace the 1.x Canary launcher: the Steam "Tibia Server" entry pointed at it.
    if [ -f "$OLD_LAUNCHER" ]; then
        mv -f "$OLD_LAUNCHER" "$OLD_LAUNCHER.canary-backup"
        ln -sf "$LAUNCHER" "$OLD_LAUNCHER"
        print_info "Old Canary launcher kept as $OLD_LAUNCHER.canary-backup; the old path now starts Crystal."
    fi
}

# ─────────────────────────────────────────
# COMPLETION
# ─────────────────────────────────────────
show_completion() {
    echo ""
    echo -e "${TBB}╔══════════════════════════════════════════════════╗${RST}"
    echo -e "${TBB}║   🛡️  YOUR TIBIA SERVER IS READY!                ║${RST}"
    echo -e "${TBB}╚══════════════════════════════════════════════════╝${RST}"
    echo ""
    echo -e "  ${WHITE}${BOLD}Server:${RST}   ${TB}Crystal + ~500 bot players + cast${RST}"
    echo -e "  ${WHITE}${BOLD}Folder:${RST}   ${TB}$SERVER_DIR${RST}"
    echo -e "  ${WHITE}${BOLD}Launcher:${RST} ${TB}~/tibia-launcher.sh${RST}"
    echo -e "  ${WHITE}${BOLD}Admin:${RST}    ${TB}@god / god12345${RST}  (change it!)"
    echo ""
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "${WHITE}${BOLD} STEP A — Get a Client${RST}"
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "  CrystalOTC was installed + configured for ${GREEN}127.0.0.1${RST} (protocol 15.30)."
    echo -e "  Client folder: ${CYAN}$CLIENT_DIR${RST}"
    echo -e "  Log in with ${GREEN}@god / god12345${RST} (admin), or ${GREEN}@cast${RST} (any password) to spectate bots."
    [ "$INSTALL_WEB" = "yes" ] && echo -e "  Register normal accounts on the website at ${GREEN}http://127.0.0.1${RST}."
    echo ""
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "${WHITE}${BOLD} STEP B — Add to Steam (Gaming Mode)${RST}"
    echo -e "${TB}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "  1. Open Steam in Desktop Mode"
    echo -e "  2. Click ${CYAN}Games${RST} → ${CYAN}Add a Non-Steam Game${RST}"
    echo -e "  3. Browse to ${CYAN}/usr/bin/${RST} → select ${CYAN}konsole${RST}"
    echo -e "  4. Right-click → Properties → rename: ${GREEN}Tibia Server${RST}"
    echo -e "  5. Set Launch Options to:"
    echo ""
    echo -e "  ${GREEN}--hold -e bash ~/tibia-launcher.sh${RST}"
    echo ""
    echo -e "  6. ${RED}Do NOT enable Proton${RST} for this entry — the server runs natively"
    echo -e "     (the launcher starts CrystalOTC through Proton/Wine by itself)."
    echo ""
    [ "$INSTALL_WEB" = "yes" ] && echo -e "  Website (account creation): ${GREEN}http://127.0.0.1:$WEB_PORT${RST} (while running)"
    echo ""
    echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo -e "${WHITE}  📦 github.com/1LineAtaTime/crystal-bots-with-cast${RST}"
    echo -e "${WHITE}  📺 youtube.com/@DadsMmoLab${RST}"
    echo -e "${WHITE}  📦 github.com/DadsMmoLab/dads-mmo-lab${RST}"
    echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${RST}"
    echo ""

    echo -e "${WHITE}Launch the Tibia server now to test it? (y/n): ${RST}"
    read -r launch_now
    if [[ "$launch_now" =~ ^[Yy]$ ]]; then
        print_info "Launching..."
        bash "$HOME/tibia-launcher.sh"
    fi
}

# The 1.x Canary install shares the ports: stop it (its files are kept).
stop_old_canary() {
    [ -d "$OLD_SERVER_DIR" ] || return 0
    print_step "Stopping the old Canary install"
    pkill -f "$OLD_SERVER_DIR/canary" 2>/dev/null || true
    if [ -f "$OLD_SERVER_DIR/mariadb-data/mysqld.pid" ]; then
        mysqladmin --socket="$OLD_SERVER_DIR/mariadb-data/mysql.sock" shutdown 2>/dev/null \
            || kill "$(cat "$OLD_SERVER_DIR/mariadb-data/mysqld.pid")" 2>/dev/null || true
    fi
    print_success "Old Canary install stopped (folder kept: $OLD_SERVER_DIR)"
}

print_header
check_system
show_summary
stop_old_canary
install_deps
install_server
init_database
setup_web
setup_client
setup_launcher
show_completion
