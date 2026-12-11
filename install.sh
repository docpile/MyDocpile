#!/bin/bash

# ==========================================================================
#  UI HELPER FUNCTIONS & COLOR DETECTION
# ==========================================================================
if [ -t 1 ] && command -v tput >/dev/null 2>&1 && [ "$(tput colors 2>/dev/null || echo 0)" -ge 8 ]; then
    RESET='\033[0m'
    BOLD='\033[1m'
    BLUE='\033[34m'
    GREEN='\033[32m'
    YELLOW='\033[33m'
    RED='\033[31m'
    CYAN='\033[36m'

    msg_header()  { echo -e "\n${BOLD}${CYAN}=======================================================================${RESET}"; echo -e "${BOLD}${CYAN}  $1${RESET}"; echo -e "${BOLD}${CYAN}=======================================================================${RESET}\n"; }
    msg_info()    { echo -e "${BLUE}[ℹ]${RESET} $1"; }
    msg_success() { echo -e "${GREEN}[✔]${RESET} $1"; }
    msg_warn()    { echo -e "${YELLOW}[!]${RESET} $1"; }
    msg_error()   { echo -e "${RED}[✖]${RESET} $1"; }
    msg_ask_nl()  { echo -e "${BOLD}    $1${RESET}"; }
    msg_ask()     { echo -ne "${BOLD}${CYAN}[?]${RESET} $1"; }
else
    msg_header()  { echo ""; echo "======================================================================="; echo "  $1"; echo "======================================================================="; echo ""; }
    msg_info()    { echo "[i] $1"; }
    msg_success() { echo "[v] $1"; }
    msg_warn()    { echo "[!] $1"; }
    msg_error()   { echo "[x] $1"; }
    msg_ask()     { echo -n "[?] $1"; }
fi

if [ "$EUID" -ne 0 ]; then
    msg_info "Not running as root. Attempting to elevate privileges via sudo..."
    if command -v sudo >/dev/null 2>&1; then
        exec sudo bash "$0" "$@"
        exit 0
    else
        msg_error "sudo is not installed. Please run as root."
        exit 1
    fi
fi

# --------------------------------------------------------------------------
#   GLOBAL LOGGING SETUP
# --------------------------------------------------------------------------
CLOUD_DIR="/var/lib/mydocpile"
LOG_FILE="$CLOUD_DIR/install.log"
STATE_FILE="$CLOUD_DIR/.install_state"
PKG_STATE_FILE="$CLOUD_DIR/.installed_packages"

mkdir -p "$CLOUD_DIR"
touch "$LOG_FILE"

# Redirect normal stdout/stderr to tee. 
# This logs UI messages to the file with timestamps while keeping them visible on screen.
exec > >(tee >(while IFS= read -r line; do echo "[$(date +'%Y-%m-%d %H:%M:%S')] $line" | sed 's/\x1b\[[0-9;]*m//g' >> "$LOG_FILE" 2>/dev/null; done)) 2>&1
echo -e "\n--- MyDocpile Setup Session Started ---"

msg_header "System Configuration & Installer: MyDocpile"

# --------------------------------------------------------------------------
#   OS & PACKAGE MANAGER DETECTION
# --------------------------------------------------------------------------
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$ID
    OS_LIKE=$ID_LIKE
else
    msg_error "Cannot detect OS. /etc/os-release is missing."
    exit 1
fi

PKG_MNGR=""
if [[ "$OS" == *"debian"* ]] || [[ "$OS_LIKE" == *"debian"* ]] || [[ "$OS" == *"ubuntu"* ]]; then
    PKG_MNGR="apt"
elif [[ "$OS" == *"fedora"* ]] || [[ "$OS_LIKE" == *"fedora"* ]] || [[ "$OS" == *"rhel"* ]] || [[ "$OS" == *"centos"* ]] || [[ "$OS" == *"almalinux"* ]]; then
    command -v dnf >/dev/null 2>&1 && PKG_MNGR="dnf" || PKG_MNGR="yum"
elif [[ "$OS" == *"arch"* ]] || [[ "$OS_LIKE" == *"arch"* ]]; then
    PKG_MNGR="pacman"
elif [[ "$OS" == *"suse"* ]] || [[ "$OS_LIKE" == *"suse"* ]]; then
    PKG_MNGR="zypper"
else
    msg_error "Unsupported Linux distribution."
    exit 1
fi

msg_info "Detected OS: $PRETTY_NAME"
msg_info "Using Package Manager: $PKG_MNGR"
msg_info "Log file located at: $LOG_FILE"

# --------------------------------------------------------------------------
#   STATE MANAGEMENT & LOGGING FUNCTIONS
# --------------------------------------------------------------------------
function save_state() {
    msg_info "Saving installation state..."
    cat << EOF > "$STATE_FILE"
main_domain="$main_domain"
wwwuser="$wwwuser"
www_group="$www_group"
PHP_VERSION="$PHP_VERSION"
www="$www"
secure_code="$secure_code"
opt_cloud="$opt_cloud"
ocr_langs="${ocr_langs[*]}"
opt_mailparse="$opt_mailparse"
opt_passkeys="$opt_passkeys"
PHP_BIN="$PHP_BIN"
home_NAS_network="$home_NAS_network"
home_NAS_autologin="$home_NAS_autologin"
use_oo="$use_oo"
install_local_oo="$install_local_oo"
oo_subdomain="$oo_subdomain"
oo_secret="$oo_secret"
oo_url="$oo_url"
setup_oo_proxy="$setup_oo_proxy"
install_imap_pooler="$install_imap_pooler"
EOF
    msg_success "State saved to $STATE_FILE."
}

function load_state() {
    if [ -f "$STATE_FILE" ]; then
        source "$STATE_FILE"
        ocr_langs=($ocr_langs) # Re-array
		secure_code=${secure_code:-none}
        msg_success "Loaded previous installation state."
    else
        msg_error "No installation state found. Please run a full install first."
        exit 1
    fi
}

function mark_package_installed() {
    echo "$1" >> "$PKG_STATE_FILE"
}

# Wrapper to execute commands silently on screen, but fully verbosely in the logfile
function execute_logged() {
    set -o pipefail
    "$@" 2>&1 | while IFS= read -r line; do 
        echo "[$(date +'%Y-%m-%d %H:%M:%S')] [CMD] $line" >> "$LOG_FILE"
    done
    local status=$?
    set +o pipefail
    return $status
}

# --------------------------------------------------------------------------
#   CORE FUNCTIONS
# --------------------------------------------------------------------------
function fetch_repository_if_missing() {
    local target_dir="/tmp/mydocpile_repo"
    local source_cloud="./cloud (not on www-root!)"
    local source_www="./www-root"

    if [ ! -d "$source_cloud" ] || [ ! -d "$source_www" ]; then
        msg_info "Local application directories not found. Fetching from repository..."

        # Ensure git is installed
        if ! command -v git >/dev/null 2>&1; then
            if [[ "$PKG_MNGR" == "apt" ]]; then execute_logged apt-get install -y git
            elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then execute_logged $PKG_MNGR install -y git
            elif [[ "$PKG_MNGR" == "pacman" ]]; then execute_logged pacman -S --noconfirm git
            elif [[ "$PKG_MNGR" == "zypper" ]]; then execute_logged zypper install -y git
            fi
        fi

        local repo_url="https://github.com/docpile/MyDocpile.git"
        
        if [ -d "$target_dir/.git" ]; then
            msg_info "Repository exists in $target_dir, updating automatically..."
            cd "$target_dir" || exit
            execute_logged git remote set-url origin "$repo_url"
            execute_logged git fetch --all
            execute_logged git -c core.autocrlf=false reset --hard origin/main
            cd - > /dev/null || exit
        else
            msg_info "Cloning repository..."
            rm -rf "$target_dir"
            execute_logged git clone "$repo_url" "$target_dir"
        fi

        SRC_DIR="$target_dir"
        msg_success "Application files fetched successfully."
    else
        msg_info "Local application files found. Skipping fresh clone."
		SRC_DIR="."
        
        # Comprehensive update logic if the script is run in an existing Git directory
        if [ -d ".git" ]; then
            msg_info "Local git repository detected, checking for updates..."
            local repo_url="https://github.com/docpile/MyDocpile.git"
            execute_logged git remote set-url origin "$repo_url"
            execute_logged git fetch --all
            execute_logged git -c core.autocrlf=false reset --hard origin/main
            msg_success "Local repository updated cleanly."
        fi
    fi
}

function detect_php_binary() {
    local allow_missing="${1:-}"
    msg_info "Detecting correct PHP executable for version $PHP_VERSION..."
    PHP_BIN=""
    if command -v plesk >/dev/null 2>&1; then
        [ -x "/opt/plesk/php/$PHP_VERSION/bin/php" ] && PHP_BIN="/opt/plesk/php/$PHP_VERSION/bin/php"
    elif [ -d "/usr/local/ispconfig" ] && [ -x "/opt/php-$PHP_VERSION/bin/php" ]; then
        PHP_BIN="/opt/php-$PHP_VERSION/bin/php"
    else
        if command -v "php$PHP_VERSION" >/dev/null 2>&1; then
            PHP_BIN=$(command -v "php$PHP_VERSION")
        elif command -v php >/dev/null 2>&1; then
            local sys_ver
            sys_ver=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)
            if [ "$sys_ver" = "$PHP_VERSION" ]; then
                PHP_BIN=$(command -v php)
            fi
        fi
    fi

    if [ -z "$PHP_BIN" ] || [ ! -x "$PHP_BIN" ]; then
        if [ "$allow_missing" = "--allow-missing" ]; then
            PHP_BIN="(will be installed)"
            msg_warn "PHP $PHP_VERSION not found yet; it will be installed during setup."
            return 0
        fi
        msg_error "Could not locate PHP binary for version $PHP_VERSION."
        exit 1
    fi
    msg_success "Using PHP binary: $PHP_BIN"
}

function gather_configuration() {
    DEFAULT_USER="www-data"
    DEFAULT_GROUP="www-data"
    DEFAULT_WWW="/var/www/html"
    DEFAULT_PHP_VERSION="8.5"

    echo ""
    msg_ask_nl "Welcome to the MyDocpile Configuration!"

     msg_ask_nl "Before installing, you must read and agree to the Freeware Public Licence (FPL)."
     msg_ask_nl "The full license text is available at: https://github.com/docpile/MyDocpile/blob/main/LICENSE.MD"
     msg_ask "Do you agree to the terms of the license? (y/N): " 
     read agree_license
     if [[ ! "$agree_license" =~ ^[Yy]$ ]]; then
         msg_error "You must agree to the license to install this software. Aborted."
         exit 0
     fi

    msg_ask_nl "Ensure you have a web server, PHP, and local mail server ready."
    msg_ask "Is your environment ready to proceed? (y/N): " 
    read agree_start
    if [[ ! "$agree_start" =~ ^[Yy]$ ]]; then
        msg_warn "Aborted by user."
        exit 0
    fi

    echo ""
    msg_ask "Enter the main domain for the cloud (e.g., example.com): " 
    read main_domain

	echo ""
    msg_ask_nl "Enter all allowed domain names" 
    msg_ask_nl "Also include all domain aliases (space-separated)" 
    msg_ask "Default: [$main_domain]: " 
    read -a allowed_domains
    if [ ${#allowed_domains[@]} -eq 0 ]; then
        allowed_domains=("$main_domain")
    fi

	echo ""
    msg_ask_nl "Among these, which are WEBMAIL ONLY domains?" 
    msg_ask_nl "Meaning no file cloud would be displayed there" 
    msg_ask_nl "(e.g. webmail.example.com)" 
    msg_ask "Space-separated, simply leave blank for none: " 
    read -a webmail_domains

    if command -v plesk >/dev/null 2>&1; then
        msg_info "Plesk detected."
        DEFAULT_GROUP="psacln"
        DEFAULT_WWW="/var/www/vhosts/$main_domain/httpdocs"
        if [ -d "$DEFAULT_WWW" ]; then
            DETECTED_USER=$(stat -c '%U' "$DEFAULT_WWW" 2>/dev/null)
            DETECTED_GROUP=$(stat -c '%G' "$DEFAULT_WWW" 2>/dev/null)
        else
            DETECTED_USER=$(plesk bin domain -i "$main_domain" 2>/dev/null | grep "FTP Login" | awk '{print $3}')
            DETECTED_GROUP=$(id -gn "$DETECTED_USER" 2>/dev/null)
        fi

        wwwuser=${DETECTED_USER:-$main_domain}
        DETECTED_USER=${wwwuser:-$DEFAULT_USER}
        DETECTED_GROUP=${DETECTED_GROUP:-$DEFAULT_GROUP}

    elif [ -d "/usr/local/ispconfig" ]; then
        msg_info "ISPConfig detected."
        DEFAULT_WWW="/var/www/$main_domain/web"
        if [ -d "$DEFAULT_WWW" ]; then
            DETECTED_USER=$(stat -c '%U' "$DEFAULT_WWW" 2>/dev/null)
            DETECTED_GROUP=$(stat -c '%G' "$DEFAULT_WWW" 2>/dev/null)
        else
            msg_warn "Web directory not found at $DEFAULT_WWW. Assuming defaults."
            DETECTED_USER=$DEFAULT_USER
            DETECTED_GROUP=$DEFAULT_GROUP
        fi

    else
        msg_info "Assuming standard Linux environment."
        DETECTED_USER=$(ps axo user,comm | grep -E '(apache2|httpd|nginx)' | grep -v root | head -n 1 | awk '{print $1}')
        DETECTED_USER=${DETECTED_USER:-$DEFAULT_USER}
        DETECTED_GROUP=$(id -gn "$DETECTED_USER" 2>/dev/null)
        DETECTED_GROUP=${DETECTED_GROUP:-$DEFAULT_GROUP}

    fi

	echo ""
	msg_ask_nl "We also need to set the rights for the new directories." 
    msg_ask "Enter web user [$DETECTED_USER]: " 
    read wwwuser
    wwwuser=${wwwuser:-$DETECTED_USER}

    msg_ask "Enter web group [$DETECTED_GROUP]: " 
    read www_group
    www_group=${www_group:-$DETECTED_GROUP}


	echo ""
    msg_ask_nl "Now we need the PHP version (minimum 8.4, preferred: 8.5)."
    while true; do
        msg_ask "Enter the PHP version to use [$DEFAULT_PHP_VERSION]: "
        read input_php_version
        PHP_VERSION="${input_php_version:-$DEFAULT_PHP_VERSION}"
        if [[ "$PHP_VERSION" =~ ^8\.([4-9]|[1-9][0-9])$ ]] || [[ "$PHP_VERSION" =~ ^9\.[0-9]+$ ]]; then
            break
        fi
        msg_error "Unsupported PHP version '$PHP_VERSION'. Minimum required version is 8.4 (preferred: 8.5)."
    done

	echo ""
	msg_ask_nl "Where are the public files for domain $main_domain stored?" 
    msg_ask "Enter target www-root path [$DEFAULT_WWW]: " 
    read www
    www=${www:-$DEFAULT_WWW}

	echo ""
	msg_ask_nl "For 2FA setup we need the email sender address." 
    msg_ask "Enter the email sender address [no_reply@$main_domain]: " 
    read email_sender
    email_sender=${email_sender:-no_reply@$main_domain}

	echo ""
	msg_ask_nl "Now some more general questions." 
    msg_ask "Should logins be IP-bound? (true/false) [true]: " 
    read ip_bound
    ip_bound=${ip_bound:-true}

    msg_ask "Enter the timezone [Europe/Berlin]: " 
    read timezone
    timezone=${timezone:-Europe/Berlin}

    msg_ask "Max public share upload quota (e.g., 2G) [1G]: " 
    read public_quota
    public_quota=${public_quota:-4G}

    msg_ask "Max ZIP download size [400M]: " 
    read max_zip_size
    max_zip_size=${max_zip_size:-400M}

    msg_ask "Icon cache dir [/home/mydocpile/icon_cache]: " 
    read icon_cache
    icon_cache=${icon_cache:-/home/mydocpile/icon_cache}

    msg_ask "Preview cache dir [/home/mydocpile/preview_cache]: " 
    read preview_cache
    preview_cache=${preview_cache:-/home/mydocpile/preview_cache}

	echo ""
    msg_ask_nl "Optional Components setup." 
    msg_ask "Enable ClamAV on the cloud? (y/N): "
    read clamav_enabled
    clamav_enabled=${clamav_enabled:-N}

    msg_ask "Enable OnlyOffice integration? (y/N): " 
    read use_oo
    if [[ "$use_oo" =~ ^[Yy]$ ]]; then
        msg_ask "Install a LOCAL OnlyOffice instance via Docker now? (y/N): "
        read install_local_oo
        if [[ "$install_local_oo" =~ ^[Yy]$ ]]; then
            msg_ask "Subdomain prefix for OnlyOffice proxy [ooffice]: "
            read oo_prefix
            oo_prefix=${oo_prefix:-ooffice}
            oo_subdomain="${oo_prefix}.${main_domain}"
            oo_url="https://${oo_subdomain}/"
            # Generate a secure bash-friendly random string
            oo_secret=$(tr -dc 'A-Za-z0-9!@#%^&*_+-' </dev/urandom | head -c 64)
            msg_ask "Attempt automatic Nginx/Let's Encrypt proxy setup for $oo_subdomain? (Y/n): "
            read setup_oo_proxy
            setup_oo_proxy=${setup_oo_proxy:-Y}
        else
            msg_ask "OnlyOffice Shared JWT Secret: " 
            read oo_secret
            msg_ask "OnlyOffice URL (e.g., https://office.example.com/): " 
            read oo_url
        fi
    fi

    msg_ask "Install and start local IMAP Connection Pooler service? (Y/n): " 
    read install_imap_pooler
    install_imap_pooler=${install_imap_pooler:-Y}

    msg_ask "Office365 (Azure) Client ID (for webmail in outlook.com, leave blank to skip): " 
    read o365_client_id
    if [ -n "$o365_client_id" ]; then
        msg_ask "O365 Client Secret: " 
        read o365_client_secret
    fi

    msg_ask "Install Full Text Search (Recoll, Tesseract, OCR)? (Y/n): " 
    read opt_cloud
    opt_cloud=${opt_cloud:-Y}

    if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
        msg_ask "OCR languages (space-separated) [eng deu]: " 
        read -a ocr_langs
        if [ ${#ocr_langs[@]} -eq 0 ]; then
            ocr_langs=("eng" "deu")
        fi
    fi

    msg_ask "Install Mailparse PHP extension (performance enhancement for webmail)? (Y/n): " 
    read opt_mailparse
    opt_mailparse=${opt_mailparse:-Y}

    msg_ask "Enable Passkey (WebAuthn) passwordless & 2FA login support? (Y/n): "
    read opt_passkeys
    opt_passkeys=${opt_passkeys:-Y}
	
    home_NAS_network="false"
    home_NAS_autologin="false"
    PRIMARY_IP=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}')
    if [[ "$PRIMARY_IP" =~ ^10\..* ]] || [[ "$PRIMARY_IP" =~ ^192\.168\..* ]] || [[ "$PRIMARY_IP" =~ ^172\.(1[6-9]|2[0-9]|3[0-1])\..* ]]; then
        echo ""
        msg_ask_nl "Private network detected ($PRIMARY_IP)."
        msg_ask "Enable Home NAS mode (allows non-SSL & disables minification)? (y/N): "
        read ask_nas
        if [[ "$ask_nas" =~ ^[Yy]$ ]]; then
            home_NAS_network="true"
            msg_ask "Enable automatic login for the first user without password? (y/N): "
            read ask_autologin
            if [[ "$ask_autologin" =~ ^[Yy]$ ]]; then
                home_NAS_autologin="true"
            fi
        fi
    fi

    secure_code=${secure_code:-none}

    prompt_admin_password
}

function prompt_admin_password() {
    echo ""
    msg_info "Please set the password for the 'cloudadmin' user."
    while true; do
        msg_ask "Enter new password: "
        read -s ADMIN_PWD
        echo ""
        msg_ask "Confirm password: "
        read -s ADMIN_PWD_CONFIRM
        echo ""
        
        # Check if empty or mismatch
        if [ -z "$ADMIN_PWD" ] || [ "$ADMIN_PWD" != "$ADMIN_PWD_CONFIRM" ]; then
            msg_error "Passwords do not match or are empty. Please try again."
            continue
        fi

        # 1. Length check
        if [ ${#ADMIN_PWD} -lt 12 ]; then
            msg_error "Password must be at least 12 characters long."
            continue
        fi

        # 2. Invalid characters check (', ", ´, `, space)
        if [[ "$ADMIN_PWD" == *" "* || "$ADMIN_PWD" == *"'"* || "$ADMIN_PWD" == *"\""* || "$ADMIN_PWD" == *"´"* || "$ADMIN_PWD" == *"\`"* ]]; then
            msg_error "Password must not contain spaces or any of the following: ' \" ´ \`"
            continue
        fi

        # 3. Complexity check (Upper, Lower, Number, Special Character)
        if [[ ! "$ADMIN_PWD" =~ [A-Z] ]] || [[ ! "$ADMIN_PWD" =~ [a-z] ]] || [[ ! "$ADMIN_PWD" =~ [0-9] ]] || [[ ! "$ADMIN_PWD" =~ [^a-zA-Z0-9] ]]; then
            msg_error "Password must contain at least one uppercase letter, one lowercase letter, one number, and one special character."
            continue
        fi

        # 4. Have I Been Pwned (HIBP) check via k-Anonymity
        if command -v sha1sum >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
            msg_info "Checking password against Have I Been Pwned database..."
            
            # Hash password to SHA-1 and convert to uppercase
            local hash=$(printf "%s" "$ADMIN_PWD" | sha1sum | awk '{print toupper($1)}')
            local prefix=${hash:0:5}
            local suffix=${hash:5:35}
            
            # Fetch hashes matching the first 5 characters
            local hibp_result=$(curl -s --connect-timeout 5 "https://api.pwnedpasswords.com/range/$prefix")
            
            # Check if our suffix is in the response (carriage return safe)
            if echo "$hibp_result" | grep -qi "^$suffix"; then
                msg_error "This password has been exposed in a known data breach (HIBP). Please choose a different one."
                continue
            fi
        else
            msg_warn "Required tools (curl, sha1sum) are missing. Skipping HIBP check."
        fi

        # All checks passed
        break
    done
}

function resolve_system_packages() {
    packages=()
    local php_pkgs=()
    local PHP_NO_DOT="${PHP_VERSION//./}"

    # 1. Determine PHP Package Names Dynamically
    if command -v plesk >/dev/null 2>&1; then
        local p="plesk-php${PHP_NO_DOT}"
        php_pkgs=("$p-imagick" "$p-intl" "$p-imap" "$p-pear" "$p-dev" "gcc" "make" "re2c")
    else
        if [[ "$PKG_MNGR" == "apt" ]]; then
            local p="php${PHP_VERSION}"
            php_pkgs=("$p-cli" "$p-fpm" "$p-mbstring" "$p-xml" "$p-curl" "$p-imagick" "$p-intl" "$p-imap" "$p-zip" "$p-apcu" "php-pear" "$p-dev")
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then
            php_pkgs=("php-cli" "php-fpm" "php-mbstring" "php-xml" "php-pecl-imagick" "php-intl" "php-imap" "php-pecl-zip" "php-pecl-apcu" "php-pear" "php-devel")
        elif [[ "$PKG_MNGR" == "pacman" ]]; then
            php_pkgs=("php-imagick" "php-intl" "php-imap" "php-apcu" "php-pear" "php")
        elif [[ "$PKG_MNGR" == "zypper" ]]; then
            php_pkgs=("php-imagick" "php-intl" "php-imap" "php-zip" "php-apcu" "php-pear" "php-devel")
        fi
    fi

    # 2. Append OS Specific Non-PHP Packages
    if [[ "$PKG_MNGR" == "apt" ]]; then
        packages=("${php_pkgs[@]}" git imagemagick ghostscript qpdf pdftk-java clamdscan ffmpeg wkhtmltopdf)
        if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
            packages+=(recoll tesseract-ocr poppler-utils)
            for lang in "${ocr_langs[@]}"; do packages+=("tesseract-ocr-$lang"); done
        fi
    elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then
        packages=("${php_pkgs[@]}" git ImageMagick ghostscript qpdf pdftk-java clamav ffmpeg wkhtmltopdf)
        if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
            packages+=(recoll tesseract poppler-utils)
            for lang in "${ocr_langs[@]}"; do packages+=("tesseract-langpack-$lang"); done
        fi
    elif [[ "$PKG_MNGR" == "pacman" ]]; then
        packages=("${php_pkgs[@]}" git imagemagick ghostscript qpdf pdftk-java clamav ffmpeg wkhtmltopdf)
        if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
            packages+=(recoll tesseract poppler)
            for lang in "${ocr_langs[@]}"; do packages+=("tesseract-data-$lang"); done
        fi
    elif [[ "$PKG_MNGR" == "zypper" ]]; then
        packages=("${php_pkgs[@]}" git ImageMagick ghostscript qpdf pdftk-java clamav ffmpeg wkhtmltopdf)
        if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
            packages+=(recoll tesseract poppler-tools)
            for lang in "${ocr_langs[@]}"; do packages+=("tesseract-ocr-$lang"); done
        fi
    fi

    composer_packages=(
        geoip2/geoip2 sabre/dav matthiasmullie/minify phpseclib/phpseclib
        ezyang/htmlpurifier php-mime-mail-parser/php-mime-mail-parser
        league/oauth2-client league/oauth2-google thenetworg/oauth2-azure 
        webklex/php-imap
    )
    if [[ "${opt_passkeys:-Y}" =~ ^[Yy]$ ]]; then
        composer_packages+=(lbuchs/webauthn)
    fi
    # Filter out already installed system packages so only missing ones remain
    local missing_packages=()
    for pkg in "${packages[@]}"; do
        if ! is_pkg_installed "$pkg"; then
            missing_packages+=("$pkg")
        fi
    done
    packages=("${missing_packages[@]}")
}

function is_pkg_installed() {
    local pkg="$1"
    if [[ "$PKG_MNGR" == "apt" ]]; then
        dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "ok installed"
    elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" || "$PKG_MNGR" == "zypper" ]]; then
        rpm -q "$pkg" >/dev/null 2>&1
    elif [[ "$PKG_MNGR" == "pacman" ]]; then
        pacman -Qq "$pkg" >/dev/null 2>&1
    fi
}

function show_configuration_summary() {

    msg_header "Configuration Summary"
    msg_info "Please review the following settings before changes are made:"
    echo ""
    echo "  Main Domain:       $main_domain"
    echo "  Web User/Group:    $wwwuser / $www_group"
    echo "  PHP Version:       $PHP_VERSION"
    echo "  PHP Binary:        $PHP_BIN"
    echo "  Target Directory:  $www"
    echo "  Email Sender:      $email_sender"
    echo "  IP Bound Logins:   $ip_bound"
    echo "  Allowed Domains:   ${allowed_domains[*]}"
    echo "  Webmail Domains:   ${webmail_domains[*]:-None}"
    echo "  Timezone:          $timezone"
    echo "  Public Quota:      $public_quota"
    echo "  Max ZIP Size:      $max_zip_size"
    echo "  Icon Cache:        $icon_cache"
    echo "  Preview Cache:     $preview_cache"
    echo "  ClamAV Enabled:    $clamav_enabled"
    echo "  Use OnlyOffice:    ${use_oo:-N}"
    if [[ "$install_local_oo" =~ ^[Yy]$ ]]; then
        echo "    -> Local Docker Install: Yes ($oo_subdomain)"
    fi
    echo "  O365 Integration:  ${o365_client_id:-None}"
    echo "  Install Search:    $opt_cloud"
    if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
        echo "  OCR Languages:     ${ocr_langs[*]}"
    fi
    echo "  IMAP Pooler Srvc:  $install_imap_pooler"
	echo "  Install Mailparse: $opt_mailparse"
	echo "  Enable Passkeys:   ${opt_passkeys:-Y}"
    if [[ "$home_NAS_network" == "true" ]]; then
        echo "  Home NAS Mode:     Enabled (Autologin: $home_NAS_autologin)"
    fi
    echo ""

    msg_info "System Packages to be installed ($PKG_MNGR):"
    if [ ${#packages[@]} -eq 0 ]; then
        echo "  -> (None. All required system packages are already installed.)"
    else
        echo "  -> ${packages[*]}"
    fi
    echo ""

    msg_info "Note: Composer and its packages will only be installed LOCALLY"
    msg_info "within the application directory. No system-wide modification."
    echo ""

    msg_ask "${BOLD}${YELLOW}Are all settings correct? Proceed with installation?${RESET} (y/N): "
    read final_confirm
    if [[ ! "$final_confirm" =~ ^[Yy]$ ]]; then
        msg_warn "Installation aborted by user before making changes."
        exit 0
    fi
}

function ensure_php_runtime() {
    if command -v plesk >/dev/null 2>&1; then
        if [ -x "/opt/plesk/php/$PHP_VERSION/bin/php" ]; then return 0; fi
        msg_info "Plesk PHP $PHP_VERSION not installed. Installing via Plesk Installer..."
        if execute_logged plesk installer add --components "php${PHP_VERSION}"; then
            msg_success "Plesk PHP $PHP_VERSION component installed."
        else
            msg_error "Failed to install Plesk PHP $PHP_VERSION component (check logfile for details)."
        fi
        return 0
    elif [ -d "/usr/local/ispconfig" ] && [ -x "/opt/php-$PHP_VERSION/bin/php" ]; then
        return 0
    fi

    if command -v "php$PHP_VERSION" >/dev/null 2>&1; then
        return 0
    elif command -v php >/dev/null 2>&1 && [ "$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)" = "$PHP_VERSION" ]; then
        return 0
    fi

    if [[ "$PKG_MNGR" == "apt" ]]; then
        execute_logged apt-get update -y
        if ! apt-cache show "php${PHP_VERSION}-cli" >/dev/null 2>&1; then
            if [[ "$OS" == *"ubuntu"* ]]; then
                msg_info "PHP $PHP_VERSION not in default Ubuntu repos. Enabling ppa:ondrej/php..."
                DEBIAN_FRONTEND=noninteractive execute_logged apt-get install -y software-properties-common
                DEBIAN_FRONTEND=noninteractive execute_logged add-apt-repository -y ppa:ondrej/php
                execute_logged apt-get update -y
            elif [[ "$OS" == *"debian"* ]] || [[ "$OS_LIKE" == *"debian"* ]]; then
                msg_info "PHP $PHP_VERSION not in default Debian repos. Enabling packages.sury.org/php..."
                DEBIAN_FRONTEND=noninteractive execute_logged apt-get install -y ca-certificates curl lsb-release apt-transport-https
                execute_logged curl -sSLo /usr/share/keyrings/deb.sury.org-php.gpg https://packages.sury.org/php/apt.gpg
                echo "deb [signed-by=/usr/share/keyrings/deb.sury.org-php.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" > /etc/apt/sources.list.d/php.list
                execute_logged apt-get update -y
            fi
        fi
    elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then
        if $PKG_MNGR module list php 2>/dev/null | grep -q "remi-${PHP_VERSION}"; then
            msg_info "Enabling PHP module stream remi-${PHP_VERSION}..."
            execute_logged $PKG_MNGR module reset -y php
            execute_logged $PKG_MNGR module enable -y "php:remi-${PHP_VERSION}"
        fi
    fi
}


function install_system_packages() {
    if [ ${#packages[@]} -eq 0 ]; then
        msg_info "All required system packages are already installed. Skipping package installation."
        return
    fi
    msg_info "Updating system repositories..."
    if [[ "$PKG_MNGR" == "apt" ]]; then execute_logged apt-get update -y
    elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then execute_logged $PKG_MNGR check-update
    elif [[ "$PKG_MNGR" == "pacman" ]]; then execute_logged pacman -Sy
    elif [[ "$PKG_MNGR" == "zypper" ]]; then execute_logged zypper refresh
    fi

    local failed=()
    for pkg in "${packages[@]}"; do
        if is_pkg_installed "$pkg"; then continue; fi

        msg_info "Installing package: $pkg..."
        if [[ "$PKG_MNGR" == "apt" ]]; then DEBIAN_FRONTEND=noninteractive execute_logged apt-get -y install "$pkg"
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then execute_logged $PKG_MNGR install -y "$pkg"
        elif [[ "$PKG_MNGR" == "pacman" ]]; then execute_logged pacman -S --noconfirm "$pkg"
        elif [[ "$PKG_MNGR" == "zypper" ]]; then execute_logged zypper install -y "$pkg"
        fi

        if [ $? -eq 0 ]; then
            msg_success "$pkg installed successfully."
            mark_package_installed "$pkg"
        else
            msg_error "Failed to install: $pkg (check logfile for details)"
            failed+=("$pkg")
        fi
    done

    if [ ${#failed[@]} -gt 0 ]; then
        msg_warn "Some packages failed to install: ${failed[*]}"
    fi
}

function install_local_onlyoffice() {
    if [[ ! "$install_local_oo" =~ ^[Yy]$ ]]; then return; fi
    msg_info "Setting up local OnlyOffice Docker container..."
    
    if ! command -v docker >/dev/null 2>&1; then
        msg_info "Docker not found. Installing Docker..."
        curl -fsSL https://get.docker.com | execute_logged bash
        systemctl enable --now docker
    fi

    local container_name="Onlyoffice"
    local work_dir="$CLOUD_DIR/onlyoffice"
    local log_dir="$work_dir/logs"
    local data_dir="$work_dir/data"
    local lib_dir="$work_dir/lib"
    local db_dir="$work_dir/db"

    mkdir -p "$log_dir" "$data_dir" "$lib_dir" "$db_dir"

    if docker ps -a --format '{{.Names}}' | grep -Eq "^${container_name}\$"; then
        msg_info "Removing existing container '$container_name'..."
        execute_logged docker stop "$container_name"
        execute_logged docker rm "$container_name"
    fi

    local dns_args="--dns 1.1.1.1 --dns 8.8.8.8"
    
    msg_info "Starting OnlyOffice container..."
    if ! execute_logged docker run -d --name "$container_name" \
        -p 127.0.0.1:8380:80 \
        $dns_args \
        --security-opt=no-new-privileges:true \
        -e NODE_OPTIONS='--disable-proto=delete' \
        -e JWT_ENABLED=true \
        -e JWT_SECRET="$oo_secret" \
        -v "$log_dir:/var/log/onlyoffice" \
        -v "$data_dir:/var/www/onlyoffice/Data" \
        -v "$lib_dir:/var/lib/onlyoffice" \
        -v "$db_dir:/var/lib/postgresql" \
        --restart always \
        onlyoffice/documentserver:latest; then
        
        msg_error "Failed to start OnlyOffice container."
    else
        msg_success "OnlyOffice container started successfully."
    fi
}

function setup_onlyoffice_proxy() {
    if [[ ! "$install_local_oo" =~ ^[Yy]$ ]] || [[ ! "$setup_oo_proxy" =~ ^[Yy]$ ]]; then return; fi
    msg_info "Configuring Nginx proxy for $oo_subdomain..."

    local proxy_conf="
# 1. Simulate the global 'map' directive for WebSockets
set \$connection_upgrade \"upgrade\";
if (\$http_upgrade = \"\") {
    set \$connection_upgrade \"close\";
}

# 2. Block unused paths
location = / { return 404; }
location ^~ /welcome/ { return 404; }
location ^~ /example/ { return 404; }
location = /info.json { return 404; }
location = /favicon.ico {
    return 404;
    log_not_found off;
    access_log off;
}

# 3. Main Proxy Location
location / {
    proxy_pass http://127.0.0.1:8380;
    proxy_http_version 1.1;
    proxy_buffering off;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection \$connection_upgrade;
    proxy_set_header Host \$http_host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_set_header X-Forwarded-Host \$http_host;
    proxy_read_timeout 3600s;
    proxy_connect_timeout 3600s;
    proxy_send_timeout 3600s;
}

# 4. Security Mitigations
if (\$query_string ~* \"(?:__proto__|constructor|execSync|child_process|process\.mainModule|eval\()\") {
    return 403;
}
if (\$request_method !~ ^(GET|POST|OPTIONS)$) {
    return 405;
}

add_header Content-Security-Policy \"frame-ancestors 'self' https://$main_domain https://*.$main_domain;\" always;
add_header X-Content-Type-Options \"nosniff\" always;
add_header X-XSS-Protection \"1; mode=block\" always;
client_max_body_size 100M;
"

    if command -v plesk >/dev/null 2>&1; then
        msg_info "Plesk detected. Creating subdomain and proxy..."
        execute_logged plesk bin subdomain --create "${oo_subdomain%%.*}" -domain "$main_domain" -www-root "/${oo_subdomain%%.*}" -empty-document-root true || true
        execute_logged plesk bin extension --exec letsencrypt cli.php -d "$oo_subdomain" -m "$email_sender" || true
        
        local plesk_conf_dir="/var/www/vhosts/system/$oo_subdomain/conf"
        mkdir -p "$plesk_conf_dir"
        echo "$proxy_conf" > "$plesk_conf_dir/vhost_nginx.conf"
        execute_logged plesk sbin httpdmng --reconfigure-domain "$oo_subdomain"
        msg_success "Plesk OnlyOffice proxy configured."

    elif [ -d "/usr/local/ispconfig" ]; then
        msg_warn "ISPConfig detected. Direct file manipulation for vhosts is overwritten by ISPConfig."
        msg_info "Please log into your ISPConfig panel and create the subdomain/site: ${BOLD}$oo_subdomain${RESET}"
        msg_info "Then navigate to ${BOLD}Sites -> $oo_subdomain -> Options -> Nginx Directives${RESET} and paste the following:"
        echo ""
        echo -e "${CYAN}# --- BEGIN NGINX DIRECTIVES FOR ISPCONFIG ---${RESET}"
        echo "$proxy_conf"
        echo -e "${CYAN}# --- END NGINX DIRECTIVES ---${RESET}"
        echo ""
        echo "$proxy_conf" > "$CLOUD_DIR/ispconfig_oo_proxy_snippet.txt"
        msg_info "A copy of this snippet has also been saved to $CLOUD_DIR/ispconfig_oo_proxy_snippet.txt for later use."

    elif command -v nginx >/dev/null 2>&1; then
        msg_info "Standard Nginx detected."
        local site_conf="/etc/nginx/sites-available/$oo_subdomain.conf"
        cat <<EOF > "$site_conf"
server {
    listen 80;
    server_name $oo_subdomain;
    $proxy_conf
}
EOF
        ln -sf "$site_conf" "/etc/nginx/sites-enabled/"
        if command -v certbot >/dev/null 2>&1; then
            execute_logged certbot --nginx -d "$oo_subdomain" --non-interactive --agree-tos -m "$email_sender" || true
        else
            msg_warn "Certbot not found. Skipping Let's Encrypt."
        fi
        execute_logged systemctl reload nginx || true
        msg_success "Standard Nginx proxy configured."
    else
        msg_warn "No supported web server found for automatic proxy configuration."
    fi
}

function deploy_application_files() {
    local update_flag=$1 # Pass "-u" for update mode
    msg_info "Deploying application files..."
	SRC_DIR=${SRC_DIR:-.}

	mkdir -p "$CLOUD_DIR"
    cp "$SRC_DIR/nginx.conf.onlyoffice-proxy.sample" "$CLOUD_DIR"/ 2>/dev/null || true
    cp "$SRC_DIR/nginx.conf.sample" "$CLOUD_DIR"/ 2>/dev/null || true
    cp "$SRC_DIR/php.ini.sample" "$CLOUD_DIR"/ 2>/dev/null || true
    cp "$SRC_DIR/install.sh" "$CLOUD_DIR/install.sh" 2>/dev/null || true
	chmod +x "$CLOUD_DIR/install.sh" 2>/dev/null || true

    mkdir -p "$CLOUD_DIR/configuration"
    cp "$SRC_DIR/configuration/signatures.json" "$CLOUD_DIR/configuration/" 2>/dev/null || true
    cp "$SRC_DIR/configuration/cloud_public_key.pem" "$CLOUD_DIR/configuration/" 2>/dev/null || true

    if [ -d "$SRC_DIR/cloud (not on www-root!)" ]; then
        cp -a $update_flag "$SRC_DIR/cloud (not on www-root!)"/. "$CLOUD_DIR"/ || true
        mkdir -p "$CLOUD_DIR/data/user_profiles"
        chmod 750 "$CLOUD_DIR/data/user_profiles"
        if [[ ! "${opt_passkeys:-Y}" =~ ^[Yy]$ ]]; then
            rm -f "$CLOUD_DIR/bin/passkey_login.php"
        fi
		
        chown -R "$wwwuser":"$www_group" "$CLOUD_DIR"
        chmod -R ug+rwX "$CLOUD_DIR"
        msg_success "Cloud files deployed."
    else
        msg_warn "Source directory '$SRC_DIR/cloud (not on www-root!)' not found."
    fi

    if [ -d "$SRC_DIR/www-root" ]; then
        mkdir -p "$www"
        cp -a $update_flag "$SRC_DIR/www-root"/. "$www"/ || true
        chown -R "$wwwuser":"$www_group" "$www"
        msg_success "WWW files deployed."
    else
        msg_warn "Source directory '$SRC_DIR/www-root' not found."
    fi
}

function generate_config() {
    msg_info "Generating configuration file..."
    local config_dir="$CLOUD_DIR/configuration"
    mkdir -p "$config_dir"
    local config_file="$config_dir/config.php"

    local api_key=$(tr -dc 'A-Za-z0-9!@#$%^&*()_+-=<>?' </dev/urandom | head -c 62)
    local cookie_secret=$(tr -dc 'A-Za-z0-9!@#$%^&*()_+-=<>?' </dev/urandom | head -c 54)
    local php_allowed_domains=$(printf "'%s', " "${allowed_domains[@]}" | sed 's/, $//')
    local php_webmail_domains=$(printf "'%s', " "${webmail_domains[@]}" | sed 's/, $//')

    # Create cache directories and extra required directories
    mkdir -p "$icon_cache" "$preview_cache" /home/mydocpile/cloudadmin /home/mydocpile/dummy
    
    # Set permissions for /home/mydocpile base
    chown -R "$wwwuser":"$www_group" /home/mydocpile
    chmod -R ug+rwX /home/mydocpile

    # Ensure permissions for cache directories if they are located outside of /home/mydocpile
    if [[ "$icon_cache" != /home/mydocpile* ]] || [[ "$preview_cache" != /home/mydocpile* ]]; then
        chown -R "$wwwuser":"$www_group" "$icon_cache" "$preview_cache"
        chmod -R ug+rwX "$icon_cache" "$preview_cache"
    fi

    local php_clamav="false"
    if [[ "$clamav_enabled" =~ ^[Yy]$ ]]; then php_clamav="true"; fi

    cat << EOF > "$config_file"
<?php
date_default_timezone_set('$timezone');

\$sys_www_dir = '$www';
\$email_sender_address = '$email_sender';
\$api_key = '$api_key';
\$cookie_secret = '$cookie_secret';
\$cookie_is_ip_bound = $ip_bound;

\$allowed_domain = [$php_allowed_domains];
\$cloud_only_domains = [$php_allowed_domains];
\$domain_webmail_only = [$php_webmail_domains];

\$cloud_share_url = 'https://$main_domain/cloud/index.php';
\$cloud_public_quotas = '$public_quota';
\$cloud_public_max_zip_size = '$max_zip_size';
\$SecureCode = '$secure_code';

\$cloud_icon_cache = '$icon_cache';
\$cloud_preview_cache = '$preview_cache';

\$cloud_clamav_enabled = $php_clamav;
\$cloud_oauth_my_domain = 'https://$main_domain/cloud/index.php';

\$MYCLOUD_O365_CLIENT_ID = '$o365_client_id';
\$MYCLOUD_O365_CLIENT_SECRET = '$o365_client_secret';
\$home_NAS_network = $home_NAS_network;
\$home_NAS_autologin = $home_NAS_autologin;
EOF

    if [[ "$use_oo" =~ ^[Yy]$ ]]; then
        cat << EOF >> "$config_file"
\$cloud_onlyoffice_Secret = '$oo_secret';
\$cloud_onlyoffice_URL = '$oo_url';
\$cloud_onlyoffice_ext_URL = '$oo_url';
EOF
    fi

    chown -R "$wwwuser":"$www_group" "$config_dir"
    chmod 640 "$config_file"
    msg_success "Configuration file created."
}

function apply_admin_password() {
    msg_info "Updating cloudadmin password..."
    local target_file="$CLOUD_DIR/configuration/users.php"
    
    if [ ! -f "$target_file" ]; then
        msg_warn "users.php not found at $target_file."
        msg_warn "Cannot set admin password automatically."
        return
    fi

    # Feed the password via STDIN to hide it from the process list (ps aux)
    echo "$ADMIN_PWD" | sudo -u "$wwwuser" "$PHP_BIN" -r '
        $pwd = trim(fgets(STDIN));
        $file = "'"$target_file"'";
        $content = file_get_contents($file);
        if ($content === false) exit(1);
        $hash = password_hash($pwd, PASSWORD_ARGON2ID);
        $pattern = "/([\047\"]cloudadmin[\047\"]\s*=>\s*)([\047\"][^\047\"]+[\047\"])/";
        $content = preg_replace_callback($pattern, function($m) use ($hash) {
            return $m[1] . "\047" . $hash . "\047";
        }, $content);
        if (file_put_contents($file, $content) !== false) {
            exit(0);
        }
        exit(1);
    '
    
    if [ $? -eq 0 ]; then
        msg_success "Admin password updated successfully."
    else
        msg_error "Failed to update admin password."
    fi
    
    # Clear sensitive variable from memory
    ADMIN_PWD=""
}

function install_composer_components() {
    msg_info "Installing Composer components locally..."
    mkdir -p "$CLOUD_DIR/.composer" 2>/dev/null
    chown "$wwwuser":"$www_group" "$CLOUD_DIR"
	chown "$wwwuser":"$www_group" "$CLOUD_DIR/.composer"
    cd "$CLOUD_DIR" || exit
    
    msg_info "Downloading local composer.phar to ensure exact PHP binary match..."
    execute_logged sudo -u "$wwwuser" "$PHP_BIN" -r "copy('https://getcomposer.org/installer', 'composer-setup.php');"
    execute_logged sudo -u "$wwwuser" COMPOSER_HOME="$CLOUD_DIR/.composer" "$PHP_BIN" composer-setup.php --quiet
    execute_logged sudo -u "$wwwuser" "$PHP_BIN" -r "unlink('composer-setup.php');"
    
    local composer_cmd="$PHP_BIN composer.phar"

    if [ ! -f "composer.phar" ]; then
        msg_error "Composer installation failed! composer.phar not found."
        return 1
    fi

    msg_success "Local Composer downloaded."
    
    for pkg in "${composer_packages[@]}"; do
        msg_info "Requiring Composer package: $pkg..."
        execute_logged sudo -u "$wwwuser" COMPOSER_HOME="$CLOUD_DIR/.composer" $composer_cmd require --no-interaction "$pkg"
    done
    msg_success "Composer dependencies installed."
}

function optional_component_mailparse() {
    if command -v plesk >/dev/null 2>&1; then
        msg_info "Installing Mailparse for Plesk PHP $PHP_VERSION..."
        PHP_PATH="/opt/plesk/php/$PHP_VERSION"
        if "$PHP_PATH/bin/php" -m | grep -q -i mailparse; then
            msg_success "Mailparse is already installed for Plesk PHP $PHP_VERSION."
            return
        fi
        if [[ "$PKG_MNGR" == "apt" ]]; then execute_logged apt-get install -y re2c gcc make plesk-php${PHP_VERSION//./}-dev
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then execute_logged $PKG_MNGR install -y re2c gcc make plesk-php${PHP_VERSION//./}-devel
        fi
        
        printf "\n" | execute_logged $PHP_PATH/bin/pecl install mailparse
        echo "extension=mailparse.so" > "$PHP_PATH/etc/php.d/mailparse.ini"
        execute_logged systemctl restart plesk-php${PHP_VERSION//./}-fpm || true
    else
        SYS_PHP_VERSION=$("$PHP_BIN" -r "echo PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;")
        msg_info "Installing Mailparse for system PHP $SYS_PHP_VERSION..."
        if "$PHP_BIN" -m | grep -q -i mailparse; then
            msg_success "Mailparse is already installed for PHP $SYS_PHP_VERSION."
            return
        fi
        if [[ "$PKG_MNGR" == "apt" ]] && apt-cache show "php${SYS_PHP_VERSION}-mailparse" >/dev/null 2>&1; then
            DEBIAN_FRONTEND=noninteractive execute_logged apt-get install -y "php${SYS_PHP_VERSION}-mailparse"
            execute_logged phpenmod -v "$SYS_PHP_VERSION" mailparse || true
            execute_logged systemctl restart "php$SYS_PHP_VERSION-fpm" php-fpm apache2 httpd nginx || true
            return
        fi
        if [[ "$PKG_MNGR" == "apt" ]]; then execute_logged apt-get install -y "php${SYS_PHP_VERSION}-dev" php-pear gcc make re2c libmagic-dev
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then execute_logged $PKG_MNGR install -y php-devel php-pear gcc make re2c file-devel
        fi
        
         if [[ "$PKG_MNGR" == "apt" ]]; then
            printf "\n" | execute_logged pecl -d "php_suffix=${SYS_PHP_VERSION}" install mailparse
        else
            printf "\n" | execute_logged pecl install mailparse
        fi
        
        if [[ "$PKG_MNGR" == "apt" ]]; then
            echo -e "; priority=30\nextension=mailparse.so" > "/etc/php/$SYS_PHP_VERSION/mods-available/mailparse.ini"
            execute_logged phpenmod -v "$SYS_PHP_VERSION" mailparse || true
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" || "$PKG_MNGR" == "zypper" ]]; then
            echo "extension=mailparse.so" > "/etc/php.d/mailparse.ini"
        elif [[ "$PKG_MNGR" == "pacman" ]]; then
            echo "extension=mailparse.so" > "/etc/php/conf.d/mailparse.ini"
        fi
        
        execute_logged systemctl restart "php$SYS_PHP_VERSION-fpm" php-fpm apache2 httpd nginx || true
    fi
}

function install_plesk_pecl_apcu() {
    if command -v plesk >/dev/null 2>&1; then
        msg_info "Installing APCu via PECL for Plesk PHP..."
        local PHP_PATH="/opt/plesk/php/$PHP_VERSION"
        
        if $PHP_PATH/bin/php -m | grep -q -i apcu; then
            msg_success "APCu is already installed."
            return
        fi
        
        printf "\n" | execute_logged $PHP_PATH/bin/pecl install apcu
        echo "extension=apcu.so" > "$PHP_PATH/etc/php.d/apcu.ini"
        execute_logged systemctl restart plesk-php${PHP_VERSION//./}-fpm || true
        
        if $PHP_PATH/bin/php -m | grep -q -i apcu; then
            msg_success "APCu installed successfully."
        else
            msg_error "Failed to install APCu (check logfile for details)."
        fi
    fi
}

function install_php_extension() {
    msg_info "Installing MyDocpile runtime extension for PHP $PHP_VERSION..."
    local so_source="$CLOUD_DIR/extension/mydocpile_runtime_${PHP_VERSION}.so"
    
    if [ ! -f "$so_source" ]; then
        msg_warn "Compiled extension for PHP $PHP_VERSION not found at $so_source."
        msg_warn "If code is encrypted, execution will fail!"
        return 1
    fi

    local ext_dir
    ext_dir=$("$PHP_BIN" -r "echo ini_get('extension_dir');" 2>/dev/null)

    if [ -z "$ext_dir" ] || [ ! -d "$ext_dir" ]; then
        msg_error "Could not determine PHP extension_dir."
        return 1
    fi

    execute_logged cp "$so_source" "$ext_dir/mydocpile_runtime.so"
    execute_logged chmod 755 "$ext_dir/mydocpile_runtime.so"

    local ini_dir
    ini_dir=$("$PHP_BIN" --ini | grep "Scan for additional .ini files in:" | sed -e 's/.*:\s*//')
    
    if command -v plesk >/dev/null 2>&1; then
        echo "extension=mydocpile_runtime.so" > "/opt/plesk/php/$PHP_VERSION/etc/php.d/00-mydocpile.ini"
        execute_logged systemctl restart plesk-php${PHP_VERSION//./}-fpm || true
    else
        SYS_PHP_VERSION=$("$PHP_BIN" -r "echo PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION;")
        if [[ "$PKG_MNGR" == "apt" ]]; then
            echo -e "; priority=00\nextension=mydocpile_runtime.so" > "/etc/php/$SYS_PHP_VERSION/mods-available/mydocpile.ini"
            execute_logged phpenmod -v "$SYS_PHP_VERSION" mydocpile || true
        elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" || "$PKG_MNGR" == "zypper" ]]; then
            echo "extension=mydocpile_runtime.so" > "${ini_dir:-/etc/php.d}/00-mydocpile.ini"
        elif [[ "$PKG_MNGR" == "pacman" ]]; then
            echo "extension=mydocpile_runtime.so" > "/etc/php/conf.d/00-mydocpile.ini"
        fi
        execute_logged systemctl restart "php$SYS_PHP_VERSION-fpm" php-fpm apache2 httpd nginx || true
    fi

    msg_success "MyDocpile runtime extension installed and services reloaded."
}

function setup_imap_pooler_service() {
    if [[ "$install_imap_pooler" =~ ^[Yy]$ ]]; then
        msg_info "Installing IMAP Connection Pooler service..."
        local service_file="$CLOUD_DIR/service.imap.pool.php"
        # Fallback if placed in a bin directory
        if [ ! -f "$service_file" ] && [ -f "$CLOUD_DIR/bin/service.imap.pool.php" ]; then 
            service_file="$CLOUD_DIR/bin/service.imap.pool.php"
        fi
        
        if [ -f "$service_file" ]; then
            execute_logged "$PHP_BIN" "$service_file" --install --user="$wwwuser"
            msg_success "IMAP Pooler installed and started."
        else
            msg_warn "Could not find service.imap.pool.php to install."
        fi
    fi
}

function remove_imap_pooler_service() {
    msg_info "Removing IMAP Connection Pooler service..."
    local service_file="$CLOUD_DIR/service.imap.pool.php"
    if [ ! -f "$service_file" ] && [ -f "$CLOUD_DIR/bin/service.imap.pool.php" ]; then 
        service_file="$CLOUD_DIR/bin/service.imap.pool.php"
    fi
    if [ -f "$service_file" ]; then
        execute_logged "$PHP_BIN" "$service_file" --remove || true
    fi
}


function setup_cronjobs() {
    msg_info "Setting up system cronjobs..."
    local cron_file="/etc/cron.d/mydocpile"
    local list_dir="/var/lib/mydocpile/lists"
    
    mkdir -p "$list_dir"
    chown "$wwwuser":"$www_group" "$list_dir"

    cat << EOF > "$cron_file"
# MyDocpile Automated Tasks
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin

# Cache refresh and recyclers cleanup (every 60 minutes)
*/60 * * * * root MEM=\$(free -m | awk '/^Mem:/{print \$7}'); [[ -z "\$MEM" || "\$MEM" -lt 512 ]] && MEM=512; sudo -u $wwwuser $PHP_BIN -d memory_limit=\${MEM}M -d max_execution_time=3550 -d opcache.enable_cli=0 -d opcache.jit=disable /var/lib/mydocpile/cloud/cronjobs.php --cache-refresh --delete-recyclers >> $list_dir/cloud.housekeeping.log 2>&1

# Weekly automated MyDocpile update (Sunday at 04:00 AM)
0 4 * * 0 root $CLOUD_DIR/install.sh --update > /dev/null 2>&1

+# Code Integrity Check (02:00 AM/PM))
+0 2/14 * * * root MEM=\$(free -m | awk '/^Mem:/{print \$7}'); [[ -z "\$MEM" || "\$MEM" -lt 512 ]] && MEM=512; sudo -u $wwwuser $PHP_BIN -d memory_limit=\${MEM}M -d max_execution_time=3550 -d opcache.enable_cli=0 -d opcache.jit=disable /var/lib/mydocpile/bin/check_integrity.php >> $list_dir/cloud.housekeeping.log 2>&1
EOF

    if [[ "$opt_cloud" =~ ^[Yy]$ ]]; then
        cat << EOF >> "$cron_file"

# Nightly Search Indexer (runs at 03:00 AM)
0 3 * * * root MEM=\$(free -m | awk '/^Mem:/{print \$7}'); [[ -z "\$MEM" || "\$MEM" -lt 512 ]] && MEM=512; sudo -u $wwwuser $PHP_BIN -d memory_limit=\${MEM}M -d max_execution_time=3550 -d opcache.enable_cli=0 -d opcache.jit=disable /var/lib/mydocpile/cloud/cronjobs.php --search-index >> $list_dir/cloud.housekeeping.log 2>&1
EOF
    fi

    chmod 644 "$cron_file"
    msg_success "Cronjobs configured in $cron_file."
}

function verify_initial_integrity() {
    if [[ "$secure_code" != "none" ]]; then
        msg_info "Running initial code integrity verification..."
        if [ -f "$CLOUD_DIR/bin/check_integrity.php" ]; then
            execute_logged sudo -u "$wwwuser" "$PHP_BIN" "$CLOUD_DIR/bin/check_integrity.php"
            if [ $? -eq 0 ]; then
                msg_success "Code integrity verified successfully."
            else
                msg_warn "Code integrity check failed. The downloaded files may have had a binary change in download."
                msg_warn "Disabling code sealing in config.php to allow the system to run..."
                sed -i "s/\\\$SecureCode = '.*';/\\\$SecureCode = 'none';/g" "$CLOUD_DIR/configuration/config.php"
                # Keep state file in sync so future updates don't unexpectedly re-brick it
                sed -i "s/secure_code=\".*\"/secure_code=\"none\"/g" "$STATE_FILE" 2>/dev/null || true
            fi
        fi
    fi
}

function update_onlyoffice_container() {
    if [[ ! "$install_local_oo" =~ ^[Yy]$ ]]; then return; fi
    msg_info "Updating local OnlyOffice Docker container via Watchtower..."
    local container_name="Onlyoffice"
    
    if ! docker ps -a --format '{{.Names}}' | grep -Eq "^${container_name}\$"; then
        msg_warn "Container '$container_name' not found. Skipping update."
        return
    fi

    if ! execute_logged docker run --rm -v /var/run/docker.sock:/var/run/docker.sock containrrr/watchtower --run-once "$container_name"; then
        msg_warn "Watchtower failed to update Onlyoffice."
    else
        msg_success "OnlyOffice container checked/updated successfully."
    fi
}

function execute_uninstall() {
    msg_info "Removing Application Files..."
    remove_imap_pooler_service
    # Remove core cloud directory
    rm -rf "$CLOUD_DIR"
    msg_success "Removed $CLOUD_DIR"

    # Remove Cronjobs
    rm -f /etc/cron.d/mydocpile
    msg_success "Removed MyDocpile cronjobs"

    # Carefully remove ONLY the MyDocpile files from www-root if source exists
    if [ -d "./www-root" ]; then
        for item in ./www-root/*; do
            target="$www/$(basename "$item")"
            rm -rf "$target"
        done
        msg_success "Removed MyDocpile files from $www"
    else
        msg_warn "Source './www-root' missing. Cannot safely determine which files in $www to remove."
        msg_warn "Please clean up $www manually to avoid deleting unrelated web files."
    fi
}

function execute_uninstall_all() {
    
    if [ -f "$PKG_STATE_FILE" ]; then
        msg_info "Removing explicitly installed system packages..."
        local pkgs_to_remove=$(cat "$PKG_STATE_FILE" | tr '\n' ' ')
        
        if [ -n "$pkgs_to_remove" ]; then
            if [[ "$PKG_MNGR" == "apt" ]]; then
                execute_logged apt-get remove -y $pkgs_to_remove
                execute_logged apt-get autoremove -y
            elif [[ "$PKG_MNGR" == "dnf" || "$PKG_MNGR" == "yum" ]]; then
                execute_logged $PKG_MNGR remove -y $pkgs_to_remove
            elif [[ "$PKG_MNGR" == "pacman" ]]; then
                execute_logged pacman -Rs --noconfirm $pkgs_to_remove
            elif [[ "$PKG_MNGR" == "zypper" ]]; then
                execute_logged zypper remove -y --clean-deps $pkgs_to_remove
            fi
            msg_success "Packages processed. Shared dependencies were preserved."
        fi
        rm -f "$PKG_STATE_FILE"
    else
        msg_info "No tracking file found for installed packages. Skipping package removal."
    fi
	execute_uninstall
}

function show_post_install_instructions() {
    msg_header "Post-Installation Instructions"
    
    # Dynamically extract base directories, sort, and deduplicate them
    local dirs=("$www" "/var/lib/mydocpile" "$(dirname "$icon_cache")" "$(dirname "$preview_cache")" "/tmp" "/dev/urandom" "/dev/shm" "/usr/bin/ffmpeg")
    local unique_dirs=($(printf "%s\n" "${dirs[@]}" | sort -u))
    local basedir_str=$(IFS=:; echo "${unique_dirs[*]}")
    
    msg_info "1. ${BOLD}${CYAN}PHP open_basedir Configuration:${RESET}"
    msg_info "   Please ensure your php.ini allows access at least to the following paths and files:"
    msg_info "   open_basedir = YOUR-CURRENT-PATHS:${BOLD}$basedir_str ${RESET}"
    msg_info ""
    
    # Determine the directory where this script resides
    local SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
    
    msg_info "2. ${BOLD}${CYAN}Reference Configurations (.sample files):${RESET}"
    msg_info "   Check the following sample configuration options in" 
	msg_info "   '$SCRIPT_DIR' to properly configure your environment:"
    msg_info "   - ${BOLD}${YELLOW}Nginx settings${RESET} (nginx.conf.sample)"
    msg_info "     (needed for webdav to work properly)"
    msg_info "   - ${BOLD}${YELLOW}PHP settings${RESET} (php.ini.sample)"
	msg_info "     (Additional PHP.PNI settings worth implementing)"
    msg_info "   - ${BOLD}${YELLOW}OnlyOffice Nginx proxy${RESET} (onlyoffice-nginx.conf.sample)"
	msg_info "     (For creating a proxy for an OnlyOffice local installation)"
    msg_info ""
}

# --------------------------------------------------------------------------
#   EXECUTION ROUTING
# --------------------------------------------------------------------------
if [[ "$1" == "--update" || "$1" == "update" ]]; then
    MODE="update"
    msg_info "Running in automated update mode."
elif [ -f "$STATE_FILE" ]; then
    msg_header "MyDocpile Management"
    echo "  1) Update        (Copy newer files, install missing dependencies)"
    echo "  2) Refresh       (Re-run whole setup, keep existing config.php)"
    echo "  3) Reinit        (Remove and completely reconfigure config.php)"
    echo "  4) Reinstall     (Wipe configuration and reinstall from scratch)"
    echo "  5) Uninstall     (Remove MyDocpile software and files)"
    echo "  6) Uninstall All (Remove software AND installed system packages)"
    echo "  7) Reset Admin   (Reset the cloudadmin password only)"
    echo "  8) Exit"
    echo ""
    msg_ask "Select an option [1-8]: "
    read MODE_SEL
    
    case $MODE_SEL in
        1) MODE="update" ;;
        2) MODE="refresh" ;;
        3) MODE="reinit" ;;
        4) MODE="reinstall" ;;
        5) MODE="uninstall" ;;
        6) MODE="uninstall_all" ;;
        7) MODE="reset_pwd" ;;
        8) msg_info "Exiting."; exit 0 ;;
        *) msg_error "Invalid option."; exit 1 ;;
    esac
else
    MODE="install"
fi

msg_header "Executing Mode: $(echo "$MODE" | tr '[:lower:]' '[:upper:]')"

case $MODE in
    install)
        gather_configuration
        resolve_system_packages
        detect_php_binary --allow-missing
        show_configuration_summary
        ensure_php_runtime
        install_system_packages
        detect_php_binary
        install_plesk_pecl_apcu
		fetch_repository_if_missing
        deploy_application_files ""
        install_php_extension
        generate_config
        install_local_onlyoffice
        setup_onlyoffice_proxy
        apply_admin_password
        install_composer_components
        if [[ "$opt_mailparse" =~ ^[Yy]$ ]]; then optional_component_mailparse; fi
		setup_cronjobs
		setup_imap_pooler_service
		verify_initial_integrity
        save_state
        show_post_install_instructions
        ;;
    reinstall)
        load_state
        rm -f "$CLOUD_DIR/configuration/config.php"
        gather_configuration
        resolve_system_packages
        detect_php_binary --allow-missing
        show_configuration_summary
        ensure_php_runtime
        install_system_packages
        detect_php_binary
        install_plesk_pecl_apcu
		fetch_repository_if_missing
        deploy_application_files ""
        install_php_extension
        generate_config
        install_local_onlyoffice
        setup_onlyoffice_proxy
        apply_admin_password
        install_composer_components
        if [[ "$opt_mailparse" =~ ^[Yy]$ ]]; then optional_component_mailparse; fi
		setup_cronjobs
		setup_imap_pooler_service
		verify_initial_integrity
        save_state
        show_post_install_instructions
        ;;
    refresh)
        load_state
        resolve_system_packages
        ensure_php_runtime
        install_system_packages
        detect_php_binary
        install_plesk_pecl_apcu
        deploy_application_files ""
		install_php_extension
        fetch_repository_if_missing
        install_composer_components
        if [[ "$opt_mailparse" =~ ^[Yy]$ ]]; then optional_component_mailparse; fi
		setup_cronjobs
		setup_imap_pooler_service
		verify_initial_integrity
        msg_success "Refresh complete. Config was left untouched."
        show_post_install_instructions
        ;;
    reinit)
        load_state
        gather_configuration
        resolve_system_packages
        ensure_php_runtime
        install_system_packages
        detect_php_binary
        install_plesk_pecl_apcu
        generate_config
        install_php_extension
        install_local_onlyoffice
        setup_onlyoffice_proxy
		verify_initial_integrity
        save_state
        msg_success "Configuration successfully re-initialized."
        ;;
    reset_pwd)
        load_state
        detect_php_binary
        prompt_admin_password
        apply_admin_password
        ;;
    update)
        load_state
        resolve_system_packages
        ensure_php_runtime
        install_system_packages
        detect_php_binary
        install_plesk_pecl_apcu
		fetch_repository_if_missing
        deploy_application_files "-u"
        install_php_extension
        install_composer_components
        update_onlyoffice_container
		setup_imap_pooler_service
		verify_initial_integrity
        msg_success "Update complete."
        show_post_install_instructions
        ;;
    uninstall)
        load_state
        execute_uninstall
        msg_success "Uninstallation complete."
        ;;
    uninstall_all)
        load_state
        execute_uninstall_all
        msg_success "Total uninstallation complete."
        ;;
esac

echo ""
msg_success "Operation Finished."
echo ""
exit 0
