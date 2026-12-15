#!/bin/bash

SOURCE="${BASH_SOURCE[0]}"
while [ -h "$SOURCE" ]; do
  SCRIPT_DIRECTORY_PATH="$( cd -P "$( dirname "$SOURCE" )" >/dev/null 2>&1 && pwd )"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
SCRIPT_DIRECTORY_PATH="$( cd -P "$( dirname "$SOURCE" )" >/dev/null 2>&1 && pwd )"

DEPLOYMENT_CONFIGURATION_FILE_PATH="${SCRIPT_DIRECTORY_PATH}/config.conf"

function throw-exception {
    echo "[ERROR] $@" >&2
    exit -1
}

function is_version_newer {
    local -r CANDIDATE_VERSION="${1}"
    local -r REFERENCE_VERSION="${2}"

    awk \
        -v "candidate_version=${CANDIDATE_VERSION}" \
        -v "reference_version=${REFERENCE_VERSION}" '
        function compare_identifiers(left, right,    count, left_count, right_count, left_part, right_part, index_, left_numeric, right_numeric) {
            left_count = split(left, left_part, ".")
            right_count = split(right, right_part, ".")
            count = left_count < right_count ? left_count : right_count

            for (index_ = 1; index_ <= count; index_++) {
                left_numeric = left_part[index_] ~ /^[0-9]+$/
                right_numeric = right_part[index_] ~ /^[0-9]+$/

                if (left_numeric && right_numeric) {
                    if (left_part[index_] + 0 != right_part[index_] + 0)
                        return left_part[index_] + 0 > right_part[index_] + 0 ? 1 : -1
                } else if (left_numeric) {
                    return -1
                } else if (right_numeric) {
                    return 1
                } else if (left_part[index_] != right_part[index_]) {
                    return left_part[index_] > right_part[index_] ? 1 : -1
                }
            }

            return left_count == right_count ? 0 : (left_count > right_count ? 1 : -1)
        }

        function compare_prereleases(left, right) {
            if (left == "" && right == "") return 0
            if (left == "") return 1
            if (right == "") return -1

            return compare_identifiers(left, right)
        }

        function compare_versions(left, right,    result, index_, left_prerelease, right_prerelease) {
            sub(/\+.*$/, "", left)
            sub(/\+.*$/, "", right)

            left_prerelease = ""
            right_prerelease = ""

            if ((index_ = index(left, "-")) > 0) {
                left_prerelease = substr(left, index_ + 1)
                left = substr(left, 1, index_ - 1)
            }

            if ((index_ = index(right, "-")) > 0) {
                right_prerelease = substr(right, index_ + 1)
                right = substr(right, 1, index_ - 1)
            }

            result = compare_identifiers(left, right)

            if (result != 0) return result

            return compare_prereleases(left_prerelease, right_prerelease)
        }

        BEGIN {
            exit (compare_versions(candidate_version, reference_version) > 0 ? 0 : 1)
        }
    '
}

function get-config-value {
    CONFIG_KEY="${1}"
    CONFIG_VALUE=$(grep "^${CONFIG_KEY}" "${DEPLOYMENT_CONFIGURATION_FILE_PATH}" | awk -F= '{print $2}')
    echo "${CONFIG_VALUE}"
}

function curl-with-github-authentication {
    if [ -n "${GITHUB_ACCESS_TOKEN}" ]; then
        local ESCAPED_GITHUB_ACCESS_TOKEN="${GITHUB_ACCESS_TOKEN//\\/\\\\}"
        ESCAPED_GITHUB_ACCESS_TOKEN="${ESCAPED_GITHUB_ACCESS_TOKEN//\"/\\\"}"
        printf 'header = "Authorization: token %s"\n' "${ESCAPED_GITHUB_ACCESS_TOKEN}" | curl --config - "$@"
    else
        curl "$@"
    fi
}

function is-rust-binary {
    local EXECUTABLE_FILE_LOCATION="${1}"

    if [ ! -f "${EXECUTABLE_FILE_LOCATION}" ]; then
        return 1
    fi

    # Rust binaries embed compiler source paths such as /rustc/<hash>/library/... .
    if grep -a -q -m 1 '/rustc/' "${EXECUTABLE_FILE_LOCATION}" 2>/dev/null; then
        return 0
    fi

    return 1
}

CPU_ARCHITECTURE=$(lscpu | grep "Architecture" | awk -F: '{print $2}' | sed 's/\s//g')

if [[ "${CPU_ARCHITECTURE}" == "x86_64" ]]; then
    PLATFORM='linux-x64'
    ARCH_PATTERN='x86_64|amd64|x64'
    RUST_ARCH_TRIPLE_PATTERN='x86_64-unknown-linux'
elif [[ "${CPU_ARCHITECTURE}" == "aarch64" ]]; then
    PLATFORM='linux-arm64'
    ARCH_PATTERN='aarch64|arm64'
    RUST_ARCH_TRIPLE_PATTERN='aarch64-unknown-linux'
else
    PLATFORM='linux-arm'
    ARCH_PATTERN='arm(?!64)'
    RUST_ARCH_TRIPLE_PATTERN='armv7-unknown-linux|arm-unknown-linux'
fi

GITHUB_USERNAME=$(get-config-value "GitHubUsername")
GITHUB_ACCESS_TOKEN=$(get-config-value "GitHubAccessToken")
GITHUB_REPOSITORY=''

INPUT_REPOSITORY="${1}" && shift

if [[ "${INPUT_REPOSITORY}" == *"/"* ]]; then
    GITHUB_USERNAME_OVERRIDE="${INPUT_REPOSITORY%%/*}"
    GITHUB_REPOSITORY="${INPUT_REPOSITORY##*/}"

    if [ "${GITHUB_USERNAME}" != "${GITHUB_USERNAME_OVERRIDE}" ]; then
        GITHUB_USERNAME="${GITHUB_USERNAME_OVERRIDE}"
        GITHUB_ACCESS_TOKEN=''
    fi
else
    GITHUB_REPOSITORY="${INPUT_REPOSITORY}"
fi

[ -z "${GITHUB_USERNAME}" ] && throw-exception "The GitHub username cannot be empty"
#[ -z "${GITHUB_ACCESS_TOKEN}" ] && throw-exception "The GitHub access token cannot be empty"
[ -z "${GITHUB_REPOSITORY}" ] && throw-exception "The GitHub repository name cannot be empty"

if [ -n "${SERVICE_INSTANCE_NAME}" ]; then
    SERVICE_NAME="${GITHUB_REPOSITORY}_${SERVICE_INSTANCE_NAME}"
else
    SERVICE_NAME="${GITHUB_REPOSITORY}"
fi

DEVICE_HOSTNAME=$(uname -n)
[[ -n "${DEVICE_HOSTNAME}" ]] || DEVICE_HOSTNAME=$(hostname)
[[ -n "${DEVICE_HOSTNAME}" ]] || DEVICE_HOSTNAME="${HOSTNAME}"
[[ -n "${DEVICE_HOSTNAME}" ]] || throw-exception "Could not determine the device hostname"

DEPLOYMENT_ROOT_DIRECTORY=$(get-config-value "DeploymentRootDirectory")
DEPLOYMENT_APPSETTINGS_FILE_PATH="${DEPLOYMENT_ROOT_DIRECTORY}/appsettings.csv"
SERVICE_ROOT_DIRECTORY="${DEPLOYMENT_ROOT_DIRECTORY}/${SERVICE_NAME}"
SERVICE_BINARIES_DIRECTORY="${SERVICE_ROOT_DIRECTORY}/bin"
SERVICE_STAGING_DIRECTORY="${SERVICE_ROOT_DIRECTORY}/.staging"
SERVICE_TEMPORARY_DIRECTORY="${SERVICE_ROOT_DIRECTORY}/tmp"
SERVICE_VERSION_FILE_LOCATION="${SERVICE_ROOT_DIRECTORY}/version"
SERVICE_LAUNCHER_FILE_LOCATION="${SERVICE_ROOT_DIRECTORY}/start"
SERVICE_UPDATE_LOCK_FILE_LOCATION="${SERVICE_ROOT_DIRECTORY}/lock.lck"
SERVICE_UPDATE_LOCK_MAX_AGE_SECONDS=600

UPDATE_LOCK_ACQUIRED=0

function release-update-lock {
    if [ "${UPDATE_LOCK_ACQUIRED}" -eq "1" ] && [ -f "${SERVICE_UPDATE_LOCK_FILE_LOCATION}" ]; then
        rm -f "${SERVICE_UPDATE_LOCK_FILE_LOCATION}"
        UPDATE_LOCK_ACQUIRED=0
    fi
}

function acquire-update-lock {
    local NOW
    local LOCK_TIMESTAMP
    local LOCK_AGE

    NOW=$(date +%s)

    while true; do
        if ( set -o noclobber; printf "%s" "${NOW}" > "${SERVICE_UPDATE_LOCK_FILE_LOCATION}" ) 2>/dev/null; then
            UPDATE_LOCK_ACQUIRED=1
            break
        fi

        [ ! -f "${SERVICE_UPDATE_LOCK_FILE_LOCATION}" ] && continue

        LOCK_TIMESTAMP=$(tr -d '[:space:]' < "${SERVICE_UPDATE_LOCK_FILE_LOCATION}")
        NOW=$(date +%s)

        if [[ "${LOCK_TIMESTAMP}" =~ ^[0-9]+$ ]]; then
            LOCK_AGE=$((NOW - LOCK_TIMESTAMP))
            if [ "${LOCK_AGE}" -ge "0" ] && [ "${LOCK_AGE}" -lt "${SERVICE_UPDATE_LOCK_MAX_AGE_SECONDS}" ]; then
                throw-exception "Another installation/update is currently running for ${SERVICE_NAME}"
            fi
        fi

        rm -f "${SERVICE_UPDATE_LOCK_FILE_LOCATION}"
        NOW=$(date +%s)
    done
}

NEEDS_UPDATE=0

echo '> Ensuring the file structure...'
[ ! -d "${SERVICE_ROOT_DIRECTORY}" ]        && mkdir -p "${SERVICE_ROOT_DIRECTORY}"
[ ! -d "${SERVICE_BINARIES_DIRECTORY}" ]    && mkdir -p "${SERVICE_BINARIES_DIRECTORY}"
[ ! -d "${SERVICE_TEMPORARY_DIRECTORY}" ]   && mkdir -p "${SERVICE_TEMPORARY_DIRECTORY}"
[ ! -f "${SERVICE_VERSION_FILE_LOCATION}" ] && touch "${SERVICE_VERSION_FILE_LOCATION}"

if [ ! -s "${SERVICE_VERSION_FILE_LOCATION}" ] || \
   [ ! "$(ls -A ${SERVICE_BINARIES_DIRECTORY})" ] || \
   [ ! -f "${SERVICE_LAUNCHER_FILE_LOCATION}" ]; then
    echo '  > Service not installed!'
    echo '    > Update required!'
    NEEDS_UPDATE=1
fi

function getLatestReleaseVersion() {
    curl-with-github-authentication \
        --silent \
        "https://api.github.com/repos/${GITHUB_USERNAME}/${GITHUB_REPOSITORY}/releases/latest" | \
            grep 'tag_name' | \
            sed 's/.*: \"v\([^\"]*\).*/\1/g'
}

echo '> Retrieving version information...'
LATEST_VERSION=$(getLatestReleaseVersion)

if [[ "${LATEST_VERSION}" == "Not Found" ]]; then
    throw-exception "Cannot find a stable version to download"
fi

echo "  > Latest version: ${LATEST_VERSION}"

if [ "${NEEDS_UPDATE}" -eq "0" ]; then
    CURRENT_VERSION=$(cat "${SERVICE_VERSION_FILE_LOCATION}")
    echo "  > Current version: ${CURRENT_VERSION}"

    if is_version_newer "${LATEST_VERSION}" "${CURRENT_VERSION}"; then
        echo "  > Update required!"
        NEEDS_UPDATE=1
    fi
fi

function download-package {
    echo '  > Downloading the latest version...'

    mapfile -t ASSET_INFO < <(
        curl-with-github-authentication \
            -s "https://api.github.com/repos/${GITHUB_USERNAME}/${GITHUB_REPOSITORY}/releases/tags/v${LATEST_VERSION}" | \
                jq -r \
                    --arg EXPECTED_ZIP_ASSET "${GITHUB_REPOSITORY}_${LATEST_VERSION}_${PLATFORM}.zip" \
                    --arg EXPECTED_TARGZ_ASSET "${GITHUB_REPOSITORY}_${LATEST_VERSION}_${PLATFORM}.tar.gz" \
                    --arg EXPECTED_TGZ_ASSET "${GITHUB_REPOSITORY}_${LATEST_VERSION}_${PLATFORM}.tgz" \
                    --arg ARCH_PATTERN "${ARCH_PATTERN}" \
                    --arg RUST_ARCH_TRIPLE_PATTERN "${RUST_ARCH_TRIPLE_PATTERN}" '
                    .assets
                    | (
                        map(select(
                            .name == $EXPECTED_ZIP_ASSET or
                            .name == $EXPECTED_TARGZ_ASSET or
                            .name == $EXPECTED_TGZ_ASSET
                        ))[0]
                        //
                        map(select(
                            (.name | test("linux"; "i")) and
                            (.name | test($ARCH_PATTERN; "i"))
                        ))[0]
                        //
                        map(select(
                            .name | test($RUST_ARCH_TRIPLE_PATTERN; "i")
                        ))[0]
                    )
                    | "\(.id)\n\(.name)\n\(.browser_download_url)\n\(.size)"
                '
    )

    local ASSET_ID="${ASSET_INFO[0]}"
    local ASSET_NAME="${ASSET_INFO[1]}"
    local ASSET_URL="${ASSET_INFO[2]}"
    local ASSET_SIZE="${ASSET_INFO[3]}"

    PACKAGE_FILE_NAME="${ASSET_NAME}"
    PACKAGE_FILE_PATH="${SERVICE_TEMPORARY_DIRECTORY}/${PACKAGE_FILE_NAME}"

    if [ -z "${ASSET_ID}" ] || [ "${ASSET_ID}" = "null" ]; then
        throw-exception "Failed to retrieve the GitHub Asset ID for ${PACKAGE_FILE_NAME}"
    fi

    local DOWNLOAD_EXIT_CODE=0
    local DOWNLOAD_ERROR_LOG="${SERVICE_TEMPORARY_DIRECTORY}/download-error.log"

    if [ -n "${GITHUB_ACCESS_TOKEN}" ]; then
        curl-with-github-authentication \
            --show-error \
            --fail \
            --location \
            --header='Accept:application/octet-stream' \
            "https://api.github.com/repos/${GITHUB_USERNAME}/${GITHUB_REPOSITORY}/releases/assets/${ASSET_ID}" \
            --output "${PACKAGE_FILE_PATH}" 2>"${DOWNLOAD_ERROR_LOG}" || DOWNLOAD_EXIT_CODE=$?
    else
        echo '  > No GitHub access token is configured; private repositories cannot be downloaded anonymously' >&2
        wget \
            "${ASSET_URL}" \
            --output-document "${PACKAGE_FILE_PATH}" 2>"${DOWNLOAD_ERROR_LOG}" || DOWNLOAD_EXIT_CODE=$?
    fi

    if [ "${DOWNLOAD_EXIT_CODE}" -ne "0" ]; then
        cat "${DOWNLOAD_ERROR_LOG}" >&2
        throw-exception "The download of ${PACKAGE_FILE_NAME} was unsuccessful (exit code ${DOWNLOAD_EXIT_CODE}). Verify GitHubAccessToken in ${DEPLOYMENT_CONFIGURATION_FILE_PATH} when the repository is private."
    fi

    local DOWNLOADED_SIZE=0
    [ -f "${PACKAGE_FILE_PATH}" ] && DOWNLOADED_SIZE=$(stat -c%s "${PACKAGE_FILE_PATH}")

    if [ "${DOWNLOADED_SIZE}" -le "0" ]; then
        throw-exception "The download of ${PACKAGE_FILE_NAME} produced a vacant file at ${PACKAGE_FILE_PATH}"
    fi

    if [[ "${ASSET_SIZE}" =~ ^[0-9]+$ ]] && [ "${DOWNLOADED_SIZE}" -ne "${ASSET_SIZE}" ]; then
        throw-exception "The download of ${PACKAGE_FILE_NAME} is incomplete: received ${DOWNLOADED_SIZE} bytes, expected ${ASSET_SIZE} bytes"
    fi
}

function is-archive {
    case "$1" in
        *.zip|*.tar.gz|*.tgz|*.tar)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

function prepare-package {
    local TARGET_DIRECTORY="${1}"

    echo '  > Preparing the package...'

    PACKAGE_FILE_PATH="${SERVICE_TEMPORARY_DIRECTORY}/${PACKAGE_FILE_NAME}"

    rm -rf "${TARGET_DIRECTORY}"
    mkdir -p "${TARGET_DIRECTORY}"

    if is-archive "${PACKAGE_FILE_NAME}"; then
        echo '    > Detected archive'

        case "${PACKAGE_FILE_NAME}" in
            *.zip)
                if ! unzip -qq "${PACKAGE_FILE_PATH}" -d "${TARGET_DIRECTORY}"; then
                    throw-exception 'Failed to extract the service package'
                fi
                ;;
            *.tar.gz|*.tgz)
                if ! tar -xzf "${PACKAGE_FILE_PATH}" -C "${TARGET_DIRECTORY}"; then
                    throw-exception 'Failed to extract the service package'
                fi
                ;;
            *.tar)
                if ! tar -xf "${PACKAGE_FILE_PATH}" -C "${TARGET_DIRECTORY}"; then
                    throw-exception 'Failed to extract the service package'
                fi
                ;;
        esac

        rm "${PACKAGE_FILE_PATH}"
    else
        echo '    > Detected single binary'

        if ! mv "${PACKAGE_FILE_PATH}" "${TARGET_DIRECTORY}/${PACKAGE_FILE_NAME}"; then
            throw-exception 'Failed to prepare the service package'
        fi
        chmod +x "${TARGET_DIRECTORY}/${PACKAGE_FILE_NAME}"
    fi
}

function get-service-executable-file-name {
    local BINARIES_DIRECTORY="${1}"
    local EXECUTABLE_FILE_NAME=''

    if ls "${BINARIES_DIRECTORY}"/*.deps.json >/dev/null 2>&1; then
        EXECUTABLE_FILE_NAME=$(ls "${BINARIES_DIRECTORY}"/*.deps.json | sed 's/\.deps\.json$//' | xargs -n1 basename)
        echo "${EXECUTABLE_FILE_NAME}"
        return 0
    fi

    # Cargo archives may nest the binary under target/<triple>/release/.
    if [ -d "${BINARIES_DIRECTORY}/target" ]; then
        EXECUTABLE_FILE_NAME=$(
            find "${BINARIES_DIRECTORY}/target" -type f -perm -u+x -name "${GITHUB_REPOSITORY}" | head -n 1 | xargs -n1 basename 2>/dev/null
        )
        if [ -z "${EXECUTABLE_FILE_NAME}" ]; then
            EXECUTABLE_FILE_NAME=$(
                find "${BINARIES_DIRECTORY}/target" -type f -path '*/release/*' -perm -u+x | head -n 1 | xargs -n1 basename 2>/dev/null
            )
        fi
        if [ -n "${EXECUTABLE_FILE_NAME}" ]; then
            echo "${EXECUTABLE_FILE_NAME}"
            return 0
        fi
    fi

    EXECUTABLE_FILE_NAME=$(
        find "${BINARIES_DIRECTORY}" -type f -name "${GITHUB_REPOSITORY}" | head -n 1 | xargs -n1 basename 2>/dev/null
    )
    if [ -n "${EXECUTABLE_FILE_NAME}" ]; then
        echo "${EXECUTABLE_FILE_NAME}"
        return 0
    fi

    if [ -n "${PACKAGE_FILE_NAME}" ] && ! is-archive "${PACKAGE_FILE_NAME}"; then
        echo "${PACKAGE_FILE_NAME}"
        return 0
    fi

    EXECUTABLE_FILE_NAME=$(
        find "${BINARIES_DIRECTORY}" -type f -perm -u+x | head -n 1 | xargs -n1 basename 2>/dev/null
    )
    if [ -n "${EXECUTABLE_FILE_NAME}" ]; then
        echo "${EXECUTABLE_FILE_NAME}"
        return 0
    fi

    echo "${PACKAGE_FILE_NAME}"
    return 0
}

function get-service-executable-file-path {
    local BINARIES_DIRECTORY="${1}"
    local EXECUTABLE_FILE_NAME="${2}"
    local LOCATED_FILE=''

    if [ -f "${BINARIES_DIRECTORY}/${EXECUTABLE_FILE_NAME}" ]; then
        echo "${BINARIES_DIRECTORY}/${EXECUTABLE_FILE_NAME}"
        return 0
    fi

    LOCATED_FILE=$(find "${BINARIES_DIRECTORY}" -type f -name "${EXECUTABLE_FILE_NAME}" | head -n 1)
    if [ -n "${LOCATED_FILE}" ]; then
        echo "${LOCATED_FILE}"
        return 0
    fi

    echo "${BINARIES_DIRECTORY}/${EXECUTABLE_FILE_NAME}"
    return 0
}

function validate-package {
    SERVICE_EXECUTABLE_FILE_NAME=$(get-service-executable-file-name "${SERVICE_STAGING_DIRECTORY}")
    SERVICE_EXECUTABLE_FILE_LOCATION=$(get-service-executable-file-path "${SERVICE_STAGING_DIRECTORY}" "${SERVICE_EXECUTABLE_FILE_NAME}")

    if [[ ! -f "${SERVICE_EXECUTABLE_FILE_LOCATION}" ]]; then
        throw-exception "The downloaded package does not contain its executable"
    fi

    chmod +x "${SERVICE_EXECUTABLE_FILE_LOCATION}"
}

function install-prepared-package {
    local SERVICE_BACKUP_DIRECTORY="${SERVICE_ROOT_DIRECTORY}/.backup"

    rm -rf "${SERVICE_BACKUP_DIRECTORY}"

    if [[ -d "${SERVICE_BINARIES_DIRECTORY}" ]]; then
        mv "${SERVICE_BINARIES_DIRECTORY}" "${SERVICE_BACKUP_DIRECTORY}"
    fi

    if ! mv "${SERVICE_STAGING_DIRECTORY}" "${SERVICE_BINARIES_DIRECTORY}"; then
        rm -rf "${SERVICE_BINARIES_DIRECTORY}"
        if [[ -d "${SERVICE_BACKUP_DIRECTORY}" ]]; then
            mv "${SERVICE_BACKUP_DIRECTORY}" "${SERVICE_BINARIES_DIRECTORY}"
        fi
        throw-exception 'Failed to install the prepared service package'
    fi

    rm -rf "${SERVICE_BACKUP_DIRECTORY}"
    printf '%s' "${LATEST_VERSION}" > "${SERVICE_VERSION_FILE_LOCATION}"
}

echo '  > Acquiring update lock...'
acquire-update-lock
trap release-update-lock EXIT

if [ "${NEEDS_UPDATE}" -eq "1" ]; then
    echo "> Updating the service..."

    download-package
    prepare-package "${SERVICE_STAGING_DIRECTORY}"
    validate-package
    install-prepared-package
fi

SERVICE_EXECUTABLE_FILE_NAME=$(get-service-executable-file-name "${SERVICE_BINARIES_DIRECTORY}")
SERVICE_EXECUTABLE_FILE_LOCATION=$(get-service-executable-file-path "${SERVICE_BINARIES_DIRECTORY}" "${SERVICE_EXECUTABLE_FILE_NAME}")

echo '> Determining the application type...'
DOTNET_DEPS_FILE_LOCATION="${SERVICE_BINARIES_DIRECTORY}/${SERVICE_EXECUTABLE_FILE_NAME}.deps.json"
APP_TYPE='BINARY'

if [ -f "${DOTNET_DEPS_FILE_LOCATION}" ]; then
    APP_TYPE='DOTNET_CORE'
    if [ $(grep -c "Microsoft\.AspNetCore\.App" "${DOTNET_DEPS_FILE_LOCATION}") -ge 1 ]; then
        APP_TYPE='ASP_DOTNET_CORE'
    fi
elif is-rust-binary "${SERVICE_EXECUTABLE_FILE_LOCATION}"; then
    APP_TYPE='RUST'
fi

echo "  > Application type: ${APP_TYPE}"

if [[ "${APP_TYPE}" == "DOTNET_CORE" || "${APP_TYPE}" == "ASP_DOTNET_CORE" ]]; then
    if find "${SERVICE_BINARIES_DIRECTORY}" -type f -name "appsettings*.json" | grep -q .; then
        echo '> Setting up application settings...'

        while IFS= read -r APPSETTING || [ -n "${APPSETTING}" ]; do
            [ -z "${APPSETTING}" ] && continue

            APPSETTING_APP=$(echo "${APPSETTING}" | awk -F, '{print $1}')
            APPSETTING_MOD=$(echo "${APPSETTING}" | awk -F, '{print $2}')
            APPSETTING_KEY=$(echo "${APPSETTING}" | awk -F, '{print $3}')
            APPSETTING_VAL=$(echo "${APPSETTING}" | sed 's/^[^,]*,[^,]*,[^,]*,//g')

            APPSETTING_VAL=$(echo "${APPSETTING_VAL}" | sed 's/%SERVICE_NAME%/'${SERVICE_NAME}'/g')
            APPSETTING_VAL=$(echo "${APPSETTING_VAL}" | sed "s|%HOSTNAME%|${DEVICE_HOSTNAME}|g")

            if [[ "${APPSETTING_APP}" != "ALL" ]] && \
               [[ "${APPSETTING_APP}" != "${SERVICE_NAME}" ]] && \
               [[ "${APPSETTING_APP}" != "${GITHUB_REPOSITORY}" ]]; then
                continue
            fi

            while IFS= read -r APPSETTINGS_FILE; do
                if ! jq -e . "${APPSETTINGS_FILE}" >/dev/null; then
                    throw-exception "Invalid JSON in ${APPSETTINGS_FILE}"
                fi

                if [[ "${APPSETTING_MOD}" == "by-key" ]]; then
                    APPSETTINGS_FILE_TEMPORARY="${APPSETTINGS_FILE}.tmp"
                    if ! jq --arg APPSETTING_KEY "${APPSETTING_KEY}" \
                        --arg APPSETTING_VAL "${APPSETTING_VAL}" \
                        'walk(if type == "object" and has($APPSETTING_KEY) then .[$APPSETTING_KEY] = $APPSETTING_VAL else . end)' \
                        "${APPSETTINGS_FILE}" > "${APPSETTINGS_FILE_TEMPORARY}"; then
                        throw-exception "Failed to update ${APPSETTINGS_FILE}"
                    fi
                    if ! jq -e . "${APPSETTINGS_FILE_TEMPORARY}" >/dev/null; then
                        throw-exception "Invalid JSON in ${APPSETTINGS_FILE_TEMPORARY}"
                    fi
                    mv "${APPSETTINGS_FILE_TEMPORARY}" "${APPSETTINGS_FILE}"
                elif [[ "${APPSETTING_MOD}" == "by-path" || "${APPSETTING_MOD}" == "by-path-json" ]]; then
                    APPSETTINGS_FILE_TEMPORARY="${APPSETTINGS_FILE}.tmp"
                    APPSETTING_PATH_FILTER='$APPSETTING_KEY | split(".") | map(if test("^[0-9]+$") then tonumber else . end)'
                    APPSETTING_JQ_FILTER="setpath(${APPSETTING_PATH_FILTER}; \$APPSETTING_VAL)"
                    if [[ "${APPSETTING_MOD}" == "by-path-json" ]]; then
                        if ! jq --arg APPSETTING_KEY "${APPSETTING_KEY}" \
                            --argjson APPSETTING_VAL "${APPSETTING_VAL}" \
                            "${APPSETTING_JQ_FILTER}" \
                            "${APPSETTINGS_FILE}" > "${APPSETTINGS_FILE_TEMPORARY}"; then
                            throw-exception "Failed to update ${APPSETTINGS_FILE}"
                        fi
                    elif ! jq --arg APPSETTING_KEY "${APPSETTING_KEY}" \
                        --arg APPSETTING_VAL "${APPSETTING_VAL}" \
                        "${APPSETTING_JQ_FILTER}" \
                        "${APPSETTINGS_FILE}" > "${APPSETTINGS_FILE_TEMPORARY}"; then
                        throw-exception "Failed to update ${APPSETTINGS_FILE}"
                    fi
                    if ! jq -e . "${APPSETTINGS_FILE_TEMPORARY}" >/dev/null; then
                        throw-exception "Invalid JSON in ${APPSETTINGS_FILE_TEMPORARY}"
                    fi
                    mv "${APPSETTINGS_FILE_TEMPORARY}" "${APPSETTINGS_FILE}"
                elif [[ "${APPSETTING_MOD}" == "by-val" ]]; then
                    APPSETTINGS_FILE_TEMPORARY="${APPSETTINGS_FILE}.tmp"
                    if ! sed \
                        -e 's|"\[*'"${APPSETTING_KEY}"'\]*"|"'"${APPSETTING_VAL}"'"|g' \
                        -e 's/\,\,*/,/g' \
                        "${APPSETTINGS_FILE}" > "${APPSETTINGS_FILE_TEMPORARY}"; then
                        throw-exception "Failed to update ${APPSETTINGS_FILE}"
                    fi
                    if ! jq -e . "${APPSETTINGS_FILE_TEMPORARY}" >/dev/null; then
                        throw-exception "Invalid JSON in ${APPSETTINGS_FILE_TEMPORARY}"
                    fi
                    mv "${APPSETTINGS_FILE_TEMPORARY}" "${APPSETTINGS_FILE}"
                fi
            done < <(find "${SERVICE_BINARIES_DIRECTORY}" -type f -name "appsettings*.json")
        done < "${DEPLOYMENT_APPSETTINGS_FILE_PATH}"
    fi
fi

LAUNCHER_REQUIRES_REGENERATION=0

if [ ! -f "${SERVICE_LAUNCHER_FILE_LOCATION}" ] || \
   ! grep -q '^exit ' "${SERVICE_LAUNCHER_FILE_LOCATION}"; then
    LAUNCHER_REQUIRES_REGENERATION=1
fi

if [ "${LAUNCHER_REQUIRES_REGENERATION}" -eq 1 ]; then
    echo '> Building the launcher script...'

    if [[ "${APP_TYPE}" = "ASP_DOTNET_CORE" ]]; then
        PORT_NUMBER="${1}"
        [ -n "${PORT_NUMBER}" ] && shift

        if [ -z "${PORT_NUMBER}" ] && [ -f "${SERVICE_LAUNCHER_FILE_LOCATION}" ]; then
            PORT_NUMBER=$(sed -n 's/^ASPNETCORE_URLS="http:\/\/\*:\([0-9]*\)".*$/\1/p' "${SERVICE_LAUNCHER_FILE_LOCATION}")
        fi

        [[ ${PORT_NUMBER} =~ [^0-9]+ ]] && throw-exception "The specified port number is invalid: ${PORT_NUMBER}"
        [ -z "${PORT_NUMBER}" ] && throw-exception 'The port number cannot be empty'
    fi

    echo '#!/bin/bash' > "${SERVICE_LAUNCHER_FILE_LOCATION}"
    echo "PREVIOUS_DIRECTORY_LOCATION=\"$(pwd)\"" >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    echo "cd \"${SERVICE_BINARIES_DIRECTORY}\"" >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    if [[ "${APP_TYPE}" = "ASP_DOTNET_CORE" ]]; then
        printf "ASPNETCORE_URLS=\"http://*:${PORT_NUMBER}\" " >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    fi
    echo "\"${SERVICE_EXECUTABLE_FILE_LOCATION}\" \$@" >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    echo 'EXIT_CODE=$?' >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    echo "cd \"\${PREVIOUS_DIRECTORY_LOCATION}\"" >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    echo 'exit ${EXIT_CODE}' >> "${SERVICE_LAUNCHER_FILE_LOCATION}"
    chmod +x "${SERVICE_LAUNCHER_FILE_LOCATION}"
fi

release-update-lock
trap - EXIT

[ ! -x "${SERVICE_EXECUTABLE_FILE_LOCATION}" ]  && chmod +x "${SERVICE_EXECUTABLE_FILE_LOCATION}"
[ ! -x "${SERVICE_LAUNCHER_FILE_LOCATION}" ]    && chmod +x "${SERVICE_LAUNCHER_FILE_LOCATION}"

echo "> Launching the service..."
sh "${SERVICE_LAUNCHER_FILE_LOCATION}" $@
