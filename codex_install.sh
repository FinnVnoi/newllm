#!/usr/bin/env bash
set -euo pipefail

DEFAULT_ENDPOINT='https://codex.finnvnoi.top/backend-api/codex'
DEFAULT_MODEL='gpt-5.6-sol'
DEFAULT_EFFORT='xhigh'
API_KEY_VARIABLE='CODEX_API_KEY'
TARGET_CATALOG_NAME='legacy_direct_model_catalog.json'
STATE_FILE_NAME='codex_custom_endpoint_unix_state'
BACKUP_DIRECTORY_NAME='codex_custom_endpoint_unix_backup'
ENV_FILE_NAME='codex_custom_endpoint.env'
PROFILE_BEGIN='# >>> codex-custom-endpoint >>>'
PROFILE_END='# <<< codex-custom-endpoint <<<'
NON_INTERACTIVE=0
DOCTOR_MODE=0
FETCH_MODELS=0
CONTEXT_WINDOW=''
CONTEXT_WINDOW_SET=0
MODE=''
MODE_SET=0

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        'Usage: ./codex_install.sh [--mode account|custom-endpoint] [--non-interactive | --doctor]' \
        '                          [--fetch-models [--context-window N]]' \
        '' \
        'Without arguments, the installer prompts for mode, endpoint, API key, model, and effort.' \
        '--non-interactive requires --mode and uses the bundled defaults.' \
        '--doctor checks the saved mode, config, and API key loading without printing the key.' \
        '--fetch-models (account mode) lets Codex read the model list from the endpoint; without it Codex uses its own catalog.' \
        '--context-window N (needs --fetch-models) writes model_context_window = N; omit it to keep the endpoint value.'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --non-interactive)
            NON_INTERACTIVE=1
            ;;
        --mode)
            [ "$#" -ge 2 ] || die '--mode requires account or custom-endpoint.'
            MODE="$2"
            MODE_SET=1
            shift
            case "$MODE" in
                account|custom-endpoint)
                    ;;
                *)
                    die '--mode must be account or custom-endpoint.'
                    ;;
            esac
            ;;
        --doctor)
            DOCTOR_MODE=1
            ;;
        --fetch-models)
            FETCH_MODELS=1
            ;;
        --context-window)
            [ "$#" -ge 2 ] || die '--context-window requires a positive integer.'
            CONTEXT_WINDOW="$2"
            CONTEXT_WINDOW_SET=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "Unknown argument: $1"
            ;;
    esac
    shift
done

if [ "$NON_INTERACTIVE" -eq 1 ] && [ "$DOCTOR_MODE" -eq 0 ] && [ "$MODE_SET" -eq 0 ]; then
    die '--non-interactive requires --mode account or --mode custom-endpoint.'
fi

if [ "$CONTEXT_WINDOW_SET" -eq 1 ]; then
    [ "$FETCH_MODELS" -eq 1 ] || die '--context-window needs --fetch-models.'
    case "$CONTEXT_WINDOW" in
        ''|*[!0-9]*) die 'Context window must be a positive integer.' ;;
    esac
    [ "$CONTEXT_WINDOW" -gt 0 ] 2>/dev/null || die 'Context window must be a positive integer.'
fi
if [ "$FETCH_MODELS" -eq 1 ] && [ "$MODE_SET" -eq 1 ] && [ "$MODE" != 'account' ]; then
    die '--fetch-models only applies to account mode.'
fi

SCRIPT_DIRECTORY="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CODEX_HOME_PATH="${CODEX_HOME:-$HOME/.codex}"
CONFIG_PATH="$CODEX_HOME_PATH/config.toml"
TARGET_CATALOG_PATH="$CODEX_HOME_PATH/$TARGET_CATALOG_NAME"
STATE_PATH="$CODEX_HOME_PATH/$STATE_FILE_NAME"
BACKUP_DIRECTORY="$CODEX_HOME_PATH/$BACKUP_DIRECTORY_NAME"
ENV_FILE_PATH="$CODEX_HOME_PATH/$ENV_FILE_NAME"
BUNDLED_CATALOG_PATH="$SCRIPT_DIRECTORY/$TARGET_CATALOG_NAME"
LEGACY_FALLBACK_PATH="$CODEX_HOME_PATH/legacy-direct-model-catalog.json"

choose_shell_profile() {
    shell_name="$(basename "${SHELL:-sh}")"
    case "$shell_name" in
        zsh)
            printf '%s\n' "$HOME/.zshrc"
            ;;
        bash)
            if [ "$(uname -s)" = 'Darwin' ]; then
                printf '%s\n' "$HOME/.bash_profile"
            else
                printf '%s\n' "$HOME/.bashrc"
            fi
            ;;
        fish)
            printf '%s\n' "$HOME/.config/fish/conf.d/codex-custom-endpoint.fish"
            ;;
        *)
            printf '%s\n' "$HOME/.profile"
            ;;
    esac
}

state_get() {
    key="$1"
    awk -v wanted="$key" '
        index($0, wanted "=") == 1 {
            print substr($0, length(wanted) + 2)
            exit
        }
    ' "$STATE_PATH"
}

sha256_file() {
    path="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$path" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$path" | awk '{print $1}'
    else
        die 'Neither sha256sum nor shasum is available.'
    fi
}

shell_quote() {
    value="$1"
    escaped="$(printf '%s' "$value" | sed "s/'/'\\\\''/g")"
    printf "'%s'" "$escaped"
}

trim_api_key() {
    printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

toml_quote() {
    value="$1"
    value="${value//\\/\\\\}"
    value="${value//\"/\\\"}"
    value="${value//$'\t'/\\t}"
    value="${value//$'\r'/\\r}"
    value="${value//$'\n'/\\n}"
    printf '"%s"' "$value"
}

remove_top_level_key() {
    key="$1"
    [ -f "$CONFIG_PATH" ] || return 0
    temporary_path="$(mktemp "$CODEX_HOME_PATH/.config-clean.XXXXXX")"
    KEY="$key" awk '
        BEGIN { key = ENVIRON["KEY"]; in_top = 1 }
        $0 ~ /^[[:space:]]*\[/ { in_top = 0 }
        in_top && $0 ~ "^[[:space:]]*" key "[[:space:]]*=" { next }
        { print }
    ' "$CONFIG_PATH" > "$temporary_path"
    cp "$temporary_path" "$CONFIG_PATH"
    rm -f "$temporary_path"
}

remove_provider_table() {
    provider_id="$1"
    [ -f "$CONFIG_PATH" ] || return 0
    temporary_path="$(mktemp "$CODEX_HOME_PATH/.config-clean.XXXXXX")"
    PROVIDER_ID="$provider_id" awk '
        BEGIN { skipping = 0 }
        $0 ~ "^[[:space:]]*\\[model_providers\\." ENVIRON["PROVIDER_ID"] "\\][[:space:]]*(#.*)?$" { skipping = 1; next }
        $0 ~ "^[[:space:]]*\\[" { skipping = 0 }
        !skipping { print }
    ' "$CONFIG_PATH" > "$temporary_path"
    cp "$temporary_path" "$CONFIG_PATH"
    rm -f "$temporary_path"
}

read_install_mode() {
    if [ "$MODE_SET" -eq 1 ]; then
        printf '%s\n' "$MODE"
        return
    fi

    printf '%s\n' 'Select installation mode:' >&2
    printf '%s\n' '  1. custom-endpoint - Use the current custom endpoint behavior without native login.' >&2
    printf '%s\n' '  2. account         - Use the native model catalog with a custom endpoint; login is not checked by the installer.' >&2
    printf 'Mode [1]: ' >&2
    IFS= read -r selection || die 'Could not read installation mode.'
    case "$selection" in
        ''|1) printf '%s\n' 'custom-endpoint' ;;
        2) printf '%s\n' 'account' ;;
        *) die 'Mode must be 1 (custom-endpoint) or 2 (account).' ;;
    esac
}

read_with_default() {
    label="$1"
    default_value="$2"
    printf '%s [%s]: ' "$label" "$default_value" >&2
    if ! IFS= read -r entered_value; then
        die "Could not read $label."
    fi
    if [ -z "$entered_value" ]; then
        printf '%s\n' "$default_value"
    else
        printf '%s\n' "$entered_value"
    fi
}

read_api_key() {
    existing_value="$(trim_api_key "$1")"
    if [ "$NON_INTERACTIVE" -eq 1 ]; then
        [ -n "$existing_value" ] || die 'CODEX_API_KEY is not set.'
        printf '%s\n' "$existing_value"
        return
    fi

    if [ -n "$existing_value" ]; then
        printf 'API key [Enter = keep current CODEX_API_KEY]: ' >&2
    else
        printf 'API key: ' >&2
    fi
    if ! IFS= read -r -s entered_value; then
        printf '\n' >&2
        die 'Could not read API key.'
    fi
    printf '\n' >&2

    entered_value="$(trim_api_key "$entered_value")"
    if [ -z "$entered_value" ]; then
        [ -n "$existing_value" ] || die 'API key cannot be empty because CODEX_API_KEY is not set.'
        printf '%s\n' "$existing_value"
    else
        printf '%s\n' "$entered_value"
    fi
}

catalog_has_model() {
    catalog_path="$1"
    model="$2"

    grep -Fq "\"slug\": \"$model\"" "$catalog_path"
}

add_custom_catalog_model() {
    catalog_path="$1"
    model="$2"
    display_name="$3"

    if command -v python3 >/dev/null 2>&1; then
        python3 - "$catalog_path" "$model" "$display_name" "$DEFAULT_MODEL" <<'PY'
import copy
import json
import sys

catalog_path, model, display_name, default_model = sys.argv[1:]
with open(catalog_path, encoding="utf-8") as catalog_file:
    catalog = json.load(catalog_file)

models = catalog.get("models", [])
if any(item.get("slug") == model for item in models):
    raise SystemExit(0)

template = next((item for item in models if item.get("slug") == default_model), None)
if template is None:
    template = models[0]

custom_model = copy.deepcopy(template)
custom_model["slug"] = model
custom_model["display_name"] = display_name
custom_model["description"] = "Custom model configured by the installer."
custom_model["availability_nux"] = None
custom_model["upgrade"] = None
priorities = [item["priority"] for item in models if isinstance(item.get("priority"), int)]
custom_model["priority"] = max(priorities, default=0) + 1
models.append(custom_model)

with open(catalog_path, "w", encoding="utf-8", newline="\n") as catalog_file:
    json.dump(catalog, catalog_file, ensure_ascii=False, indent=2)
    catalog_file.write("\n")
PY
        return
    fi

    if command -v node >/dev/null 2>&1; then
        node - "$catalog_path" "$model" "$display_name" "$DEFAULT_MODEL" <<'JS'
const fs = require("fs");
const [catalogPath, model, displayName, defaultModel] = process.argv.slice(2);
const catalog = JSON.parse(fs.readFileSync(catalogPath, "utf8"));
const models = catalog.models;
if (models.some((item) => item.slug === model)) {
    process.exit(0);
}

const template = models.find((item) => item.slug === defaultModel) ?? models[0];
const customModel = structuredClone(template);
customModel.slug = model;
customModel.display_name = displayName;
customModel.description = "Custom model configured by the installer.";
customModel.availability_nux = null;
customModel.upgrade = null;
customModel.priority =
    Math.max(0, ...models.map((item) => item.priority).filter(Number.isInteger)) + 1;
models.push(customModel);
fs.writeFileSync(catalogPath, `${JSON.stringify(catalog, null, 2)}\n`, "utf8");
JS
        return
    fi

    die 'Adding a custom model requires python3 or node.'
}

remove_shell_profile_block() {
    profile_path="$1"
    profile_existed="$2"
    [ -f "$profile_path" ] || return

    profile_temporary_path="$(mktemp "${TMPDIR:-/tmp}/codex-profile.XXXXXX")"
    awk -v begin="$PROFILE_BEGIN" -v end="$PROFILE_END" '
        $0 == begin { skipping = 1; next }
        $0 == end { skipping = 0; next }
        !skipping { print }
    ' "$profile_path" > "$profile_temporary_path"

    if [ "$profile_existed" = '0' ] && ! grep -q '[^[:space:]]' "$profile_temporary_path"; then
        rm -f "$profile_path" "$profile_temporary_path"
    else
        cp "$profile_temporary_path" "$profile_path"
        rm -f "$profile_temporary_path"
    fi
}

write_state() {
    state_temporary_path="$(mktemp "$CODEX_HOME_PATH/.codex-state.XXXXXX")"
    {
        printf 'schema_version=1\n'
        printf 'config_existed=%s\n' "$CONFIG_EXISTED"
        printf 'catalog_existed=%s\n' "$CATALOG_EXISTED"
        printf 'env_file_existed=%s\n' "$ENV_FILE_EXISTED"
        printf 'shell_profile_existed=%s\n' "$SHELL_PROFILE_EXISTED"
        printf 'shell_profile_path=%s\n' "$SHELL_PROFILE_PATH"
        printf 'installed_config_sha256=%s\n' "$INSTALLED_CONFIG_SHA256"
        printf 'installed_catalog_sha256=%s\n' "$INSTALLED_CATALOG_SHA256"
        printf 'installed_env_sha256=%s\n' "$INSTALLED_ENV_SHA256"
        printf 'mode=%s\n' "$MODE"
    } > "$state_temporary_path"
    chmod 600 "$state_temporary_path"
    mv -f "$state_temporary_path" "$STATE_PATH"
}

write_config() {
    model_line="model = $(toml_quote "$MODEL")"
    provider_line="model_provider = $(toml_quote "$PROVIDER_ID")"
    effort_line="model_reasoning_effort = $(toml_quote "$EFFORT")"
    catalog_line="model_catalog_json = $(toml_quote "$TARGET_CATALOG_PATH")"
    provider_name_line="name = $(toml_quote "$PROVIDER_NAME")"
    provider_url_line="base_url = $(toml_quote "$ENDPOINT")"
    provider_env_line="env_key = $(toml_quote "$API_KEY_VARIABLE")"
    provider_wire_line="wire_api = $(toml_quote 'responses')"
    provider_web_search_line='supports_standalone_web_search = true'
    provider_websocket_line='supports_websockets = false'
    provider_auth_line='requires_openai_auth = true'
    # codex-lb client-setup: explicit catalog URL on the same origin as base_url.
    provider_catalog_url_line="model_catalog_url = $(toml_quote "${ENDPOINT%/}/models")"
    context_line=''
    if [ "$CONTEXT_WINDOW_SET" -eq 1 ] && [ -n "$CONTEXT_WINDOW" ]; then
        context_line="model_context_window = $CONTEXT_WINDOW"
    fi
    config_input="$CONFIG_PATH"
    [ -f "$config_input" ] || config_input='/dev/null'
    config_temporary_path="$(mktemp "$CODEX_HOME_PATH/.config.toml.XXXXXX")"

    MODEL_LINE="$model_line" \
    PROVIDER_LINE="$provider_line" \
    EFFORT_LINE="$effort_line" \
    CATALOG_LINE="$catalog_line" \
    CONTEXT_LINE="$context_line" \
    FETCH_MODELS="$FETCH_MODELS" \
    PROVIDER_NAME_LINE="$provider_name_line" \
    PROVIDER_URL_LINE="$provider_url_line" \
    PROVIDER_ENV_LINE="$provider_env_line" \
    PROVIDER_WIRE_LINE="$provider_wire_line" \
    PROVIDER_WEB_SEARCH_LINE="$provider_web_search_line" \
    PROVIDER_WEBSOCKET_LINE="$provider_websocket_line" \
    PROVIDER_CATALOG_URL_LINE="$provider_catalog_url_line" \
    PROVIDER_AUTH_LINE="$provider_auth_line" \
    INSTALL_MODE="$MODE" \
    PROVIDER_ID="$PROVIDER_ID" \
    LC_ALL=C awk '
        function emit_missing_top() {
            if (!seen_model) print ENVIRON["MODEL_LINE"]
            if (!seen_effort) print ENVIRON["EFFORT_LINE"]
            if (!seen_provider) print ENVIRON["PROVIDER_LINE"]
            if (ENVIRON["INSTALL_MODE"] == "custom-endpoint" && !seen_catalog) print ENVIRON["CATALOG_LINE"]
            if (ENVIRON["CONTEXT_LINE"] != "" && !seen_context) print ENVIRON["CONTEXT_LINE"]
        }
        function emit_missing_provider() {
            if (!seen_provider_name) print ENVIRON["PROVIDER_NAME_LINE"]
            if (!seen_provider_url) print ENVIRON["PROVIDER_URL_LINE"]
            if (!seen_provider_env) print ENVIRON["PROVIDER_ENV_LINE"]
            if (!seen_provider_wire) print ENVIRON["PROVIDER_WIRE_LINE"]
            if (!seen_provider_web_search) print ENVIRON["PROVIDER_WEB_SEARCH_LINE"]
            if (ENVIRON["INSTALL_MODE"] == "account" && ENVIRON["FETCH_MODELS"] == "1" && !seen_provider_catalog_url) print ENVIRON["PROVIDER_CATALOG_URL_LINE"]
            if (ENVIRON["INSTALL_MODE"] == "account" && !seen_provider_websocket) print ENVIRON["PROVIDER_WEBSOCKET_LINE"]
            if (ENVIRON["INSTALL_MODE"] == "account" && !seen_provider_auth) print ENVIRON["PROVIDER_AUTH_LINE"]
        }
        BEGIN {
            top_finished = 0
            in_provider = 0
            provider_seen = 0
        }
        {
            line = $0
            is_table = line ~ /^[[:space:]]*\[/

            if (is_table) {
                if (!top_finished) {
                    emit_missing_top()
                    top_finished = 1
                }
                if (in_provider) {
                    emit_missing_provider()
                    in_provider = 0
                }
                if (line ~ ("^[[:space:]]*\\[[[:space:]]*model_providers\\." ENVIRON["PROVIDER_ID"] "[[:space:]]*\\][[:space:]]*(#.*)?$")) {
                    provider_seen = 1
                    in_provider = 1
                }
                print line
                next
            }

            if (!top_finished) {
                if (line ~ /^[[:space:]]*model[[:space:]]*=/) {
                    if (!seen_model) print ENVIRON["MODEL_LINE"]
                    seen_model = 1
                    next
                }
                if (line ~ /^[[:space:]]*model_provider[[:space:]]*=/) {
                    if (!seen_provider) print ENVIRON["PROVIDER_LINE"]
                    seen_provider = 1
                    next
                }
                if (line ~ /^[[:space:]]*model_reasoning_effort[[:space:]]*=/) {
                    if (!seen_effort) print ENVIRON["EFFORT_LINE"]
                    seen_effort = 1
                    next
                }
                if (line ~ /^[[:space:]]*model_catalog_json[[:space:]]*=/) {
                    if (ENVIRON["INSTALL_MODE"] == "custom-endpoint" && !seen_catalog) print ENVIRON["CATALOG_LINE"]
                    seen_catalog = 1
                    next
                }
                if (line ~ /^[[:space:]]*service_tier[[:space:]]*=/) {
                    next
                }
                if (line ~ /^[[:space:]]*model_context_window[[:space:]]*=/) {
                    # only replace the existing value when the installer was given one
                    if (ENVIRON["CONTEXT_LINE"] != "") {
                        if (!seen_context) print ENVIRON["CONTEXT_LINE"]
                        seen_context = 1
                        next
                    }
                }
                print line
                next
            }

            if (in_provider) {
                if (line ~ /^[[:space:]]*name[[:space:]]*=/) {
                    if (!seen_provider_name) print ENVIRON["PROVIDER_NAME_LINE"]
                    seen_provider_name = 1
                    next
                }
                if (line ~ /^[[:space:]]*base_url[[:space:]]*=/) {
                    if (!seen_provider_url) print ENVIRON["PROVIDER_URL_LINE"]
                    seen_provider_url = 1
                    next
                }
                if (line ~ /^[[:space:]]*env_key[[:space:]]*=/) {
                    if (!seen_provider_env) print ENVIRON["PROVIDER_ENV_LINE"]
                    seen_provider_env = 1
                    next
                }
                if (line ~ /^[[:space:]]*wire_api[[:space:]]*=/) {
                    if (!seen_provider_wire) print ENVIRON["PROVIDER_WIRE_LINE"]
                    seen_provider_wire = 1
                    next
                }
                if (line ~ /^[[:space:]]*supports_standalone_web_search[[:space:]]*=/) {
                    if (!seen_provider_web_search) print ENVIRON["PROVIDER_WEB_SEARCH_LINE"]
                    seen_provider_web_search = 1
                    next
                }
                if (line ~ /^[[:space:]]*model_catalog_url[[:space:]]*=/) {
                    if (ENVIRON["INSTALL_MODE"] == "account") {
                        # fetch -> (re)write the generated URL; no fetch -> drop it so Codex uses its own catalog
                        if (ENVIRON["FETCH_MODELS"] == "1" && !seen_provider_catalog_url) print ENVIRON["PROVIDER_CATALOG_URL_LINE"]
                        seen_provider_catalog_url = 1
                        next
                    }
                    # custom-endpoint: remove only the line a previous account install generated
                    if (line == ENVIRON["PROVIDER_CATALOG_URL_LINE"]) next
                }
                if (line ~ /^[[:space:]]*supports_websockets[[:space:]]*=/) {
                    if (ENVIRON["INSTALL_MODE"] == "account" && !seen_provider_websocket) print ENVIRON["PROVIDER_WEBSOCKET_LINE"]
                    seen_provider_websocket = 1
                    next
                }
                if (line ~ /^[[:space:]]*requires_openai_auth[[:space:]]*=/) {
                    if (ENVIRON["INSTALL_MODE"] == "account" && !seen_provider_auth) print ENVIRON["PROVIDER_AUTH_LINE"]
                    seen_provider_auth = 1
                    next
                }
            }

            print line
        }
        END {
            if (!top_finished) {
                emit_missing_top()
            }
            if (in_provider) {
                emit_missing_provider()
            } else if (!provider_seen) {
                print ""
                print "[model_providers." ENVIRON["PROVIDER_ID"] "]"
                print ENVIRON["PROVIDER_NAME_LINE"]
                print ENVIRON["PROVIDER_URL_LINE"]
                print ENVIRON["PROVIDER_ENV_LINE"]
                print ENVIRON["PROVIDER_WIRE_LINE"]
                print ENVIRON["PROVIDER_WEB_SEARCH_LINE"]
                if (ENVIRON["INSTALL_MODE"] == "account") {
                    if (ENVIRON["FETCH_MODELS"] == "1") print ENVIRON["PROVIDER_CATALOG_URL_LINE"]
                    print ENVIRON["PROVIDER_WEBSOCKET_LINE"]
                    print ENVIRON["PROVIDER_AUTH_LINE"]
                }
            }
        }
    ' "$config_input" > "$config_temporary_path"

    if [ -f "$CONFIG_PATH" ]; then
        cp "$config_temporary_path" "$CONFIG_PATH"
        rm -f "$config_temporary_path"
    else
        mv -f "$config_temporary_path" "$CONFIG_PATH"
    fi
}

# Set KEY = VALUE inside [TABLE], keeping the other keys in that table.
# Creates the table at the end of the file when it is missing.
set_table_key() {
    if [ -f "$CONFIG_PATH" ] && grep -Eq "^[[:space:]]*$1[[:space:]]*(=|\\.)" "$CONFIG_PATH"; then
        printf 'Warning: "%s" is defined inline or with dotted keys in %s; not adding %s. Add it by hand.\n' "$1" "$CONFIG_PATH" "$2" >&2
        return 0
    fi
    table_temporary_path="$(mktemp "$CODEX_HOME_PATH/.config-table.XXXXXX")"
    TABLE="$1" KEY="$2" VALUE="$3" LC_ALL=C awk '
        function flush_pending() {
            if (in_table && !done) { print ENVIRON["KEY"] " = " ENVIRON["VALUE"]; done = 1 }
        }
        BEGIN { in_table = 0; done = 0; found = 0 }
        /^[[:space:]]*[[]/ {
            flush_pending()
            header = $0
            sub(/^[[:space:]]*[[][[:space:]]*/, "", header)
            sub(/[[:space:]]*[]][[:space:]]*(#.*)?$/, "", header)
            in_table = (header == ENVIRON["TABLE"])
            if (in_table) found = 1
            print
            next
        }
        in_table && $0 ~ ("^[[:space:]]*" ENVIRON["KEY"] "[[:space:]]*=") {
            if (!done) { print ENVIRON["KEY"] " = " ENVIRON["VALUE"]; done = 1 }
            next
        }
        { print }
        END {
            flush_pending()
            if (!found) {
                print ""
                print "[" ENVIRON["TABLE"] "]"
                print ENVIRON["KEY"] " = " ENVIRON["VALUE"]
            }
        }
    ' "$CONFIG_PATH" > "$table_temporary_path"
    cp "$table_temporary_path" "$CONFIG_PATH"
    rm -f "$table_temporary_path"
}

# Remove KEY from [TABLE] (and drop the table if that leaves it empty).
remove_table_key() {
    [ -f "$CONFIG_PATH" ] || return 0
    table_temporary_path="$(mktemp "$CODEX_HOME_PATH/.config-table.XXXXXX")"
    TABLE="$1" KEY="$2" LC_ALL=C awk '
        function flush_table() {
            if (!in_table) return
            if (kept > 0) { for (i = 0; i < n; i++) print buf[i] }
            n = 0; kept = 0
        }
        BEGIN { in_table = 0; n = 0; kept = 0 }
        /^[[:space:]]*[[]/ {
            flush_table()
            header = $0
            sub(/^[[:space:]]*[[][[:space:]]*/, "", header)
            sub(/[[:space:]]*[]][[:space:]]*(#.*)?$/, "", header)
            in_table = (header == ENVIRON["TABLE"])
            if (in_table) { n = 0; buf[n++] = $0; kept = 0; next }
            print
            next
        }
        in_table {
            if ($0 ~ ("^[[:space:]]*" ENVIRON["KEY"] "[[:space:]]*=")) next
            buf[n++] = $0
            if ($0 ~ /[^[:space:]]/) kept++
            next
        }
        { print }
        END { flush_table() }
    ' "$CONFIG_PATH" > "$table_temporary_path"
    cp "$table_temporary_path" "$CONFIG_PATH"
    rm -f "$table_temporary_path"
}

write_environment_file() {
    env_temporary_path="$(mktemp "$CODEX_HOME_PATH/.codex-env.XXXXXX")"
    {
        printf 'export CODEX_BASE_URL=%s\n' "$(shell_quote "$ENDPOINT")"
        printf 'export CODEX_API_KEY=%s\n' "$(shell_quote "$API_KEY")"
        printf 'export CODEX_MODEL=%s\n' "$(shell_quote "$MODEL")"
        printf 'export CODEX_REASONING_EFFORT=%s\n' "$(shell_quote "$EFFORT")"
    } > "$env_temporary_path"
    chmod 600 "$env_temporary_path"
    mv -f "$env_temporary_path" "$ENV_FILE_PATH"
}

write_shell_profile_block() {
    profile_directory="$(dirname "$SHELL_PROFILE_PATH")"
    mkdir -p "$profile_directory"
    profile_temporary_path="$(mktemp "${TMPDIR:-/tmp}/codex-profile.XXXXXX")"

    if [ -f "$SHELL_PROFILE_PATH" ]; then
        awk -v begin="$PROFILE_BEGIN" -v end="$PROFILE_END" '
            $0 == begin { skipping = 1; next }
            $0 == end { skipping = 0; next }
            !skipping { print }
        ' "$SHELL_PROFILE_PATH" > "$profile_temporary_path"
    else
        : > "$profile_temporary_path"
    fi

    case "$SHELL_PROFILE_PATH" in
        *.fish)
            {
                printf '%s\n' "$PROFILE_BEGIN"
                printf 'if test -f %s\n' "$(shell_quote "$ENV_FILE_PATH")"
                printf '    source %s\n' "$(shell_quote "$ENV_FILE_PATH")"
                printf 'end\n'
                printf '%s\n' "$PROFILE_END"
            } >> "$profile_temporary_path"
            ;;
        *)
            {
                printf '%s\n' "$PROFILE_BEGIN"
                printf '[ -f %s ] && . %s\n' "$(shell_quote "$ENV_FILE_PATH")" "$(shell_quote "$ENV_FILE_PATH")"
                printf '%s\n' "$PROFILE_END"
            } >> "$profile_temporary_path"
            ;;
    esac

    if [ -f "$SHELL_PROFILE_PATH" ]; then
        cp "$profile_temporary_path" "$SHELL_PROFILE_PATH"
        rm -f "$profile_temporary_path"
    else
        mv -f "$profile_temporary_path" "$SHELL_PROFILE_PATH"
    fi
}

run_doctor() {
    current_api_key="$(trim_api_key "${CODEX_API_KEY:-}")"
    desired_profile_path="$(choose_shell_profile)"
    if [ -f "$STATE_PATH" ]; then
        doctor_profile_path="$(state_get shell_profile_path)"
    else
        doctor_profile_path="$desired_profile_path"
    fi

    printf 'Mode: %s\n' "$MODE"
    printf 'Shell: %s\n' "${SHELL:-unknown}"
    printf 'Expected shell profile: %s\n' "$doctor_profile_path"

    doctor_ok=1
    if [ -f "$ENV_FILE_PATH" ]; then
        saved_api_key="$(
            unset CODEX_BASE_URL CODEX_API_KEY CODEX_MODEL CODEX_REASONING_EFFORT
            . "$ENV_FILE_PATH"
            printf '%s' "${CODEX_API_KEY:-}"
        )"
        saved_api_key="$(trim_api_key "$saved_api_key")"
        printf 'Saved API key: loaded (%s characters; value hidden)\n' "${#saved_api_key}"
        if [ -z "$saved_api_key" ]; then
            doctor_ok=0
        fi
    else
        saved_api_key=''
        printf 'Saved API key: missing environment file\n'
        doctor_ok=0
    fi

    if [ -n "$current_api_key" ]; then
        printf 'Current terminal API key: loaded (%s characters; value hidden)\n' "${#current_api_key}"
    else
        printf 'Current terminal API key: not loaded\n'
        doctor_ok=0
    fi

    if [ -n "$saved_api_key" ] && [ -n "$current_api_key" ]; then
        if [ "$saved_api_key" = "$current_api_key" ]; then
            printf 'Current key matches saved key: yes\n'
        else
            printf 'Current key matches saved key: no\n'
            doctor_ok=0
        fi
    fi

    if [ -f "$doctor_profile_path" ] && grep -Fq "$PROFILE_BEGIN" "$doctor_profile_path"; then
        printf 'Automatic shell loading: configured\n'
    else
        printf 'Automatic shell loading: missing\n'
        doctor_ok=0
    fi
    if [ "$doctor_profile_path" != "$desired_profile_path" ]; then
        printf 'Shell profile migration needed: %s\n' "$desired_profile_path"
        doctor_ok=0
    fi

    if [ -f "$CONFIG_PATH" ] &&
        awk '
            /^[[:space:]]*\[model_providers\.codex\][[:space:]]*(#.*)?$/ { provider=1; next }
            /^[[:space:]]*\[/ { provider=0 }
            provider && /^[[:space:]]*supports_standalone_web_search[[:space:]]*=[[:space:]]*true[[:space:]]*(#.*)?$/ { found=1 }
            END { exit !found }
        ' "$CONFIG_PATH"; then
        printf 'Standalone web search capability: configured\n'
    else
        printf 'Standalone web search capability: missing or disabled; rerun the installer\n'
        doctor_ok=0
    fi

    if [ "$MODE" = 'account' ] && [ -f "$CONFIG_PATH" ] &&
        grep -Eq '^[[:space:]]*model_provider[[:space:]]*=[[:space:]]*"codex"' "$CONFIG_PATH" &&
        awk '/^[[:space:]]*\[model_providers\.codex\][[:space:]]*$/ { provider=1; next } /^[[:space:]]*\[/ { provider=0 } provider && /^[[:space:]]*name[[:space:]]*=[[:space:]]*"openai"/ { name=1 } provider && /^[[:space:]]*base_url[[:space:]]*=[[:space:]]*"https?:\/\// { url=1 } provider && /^[[:space:]]*env_key[[:space:]]*=[[:space:]]*"CODEX_API_KEY"/ { key=1 } provider && /^[[:space:]]*wire_api[[:space:]]*=[[:space:]]*"responses"/ { wire=1 } provider && /^[[:space:]]*supports_websockets[[:space:]]*=[[:space:]]*false/ { ws=1 } provider && /^[[:space:]]*requires_openai_auth[[:space:]]*=[[:space:]]*true/ { auth=1 } END { exit !(name && url && key && wire && ws && auth) }' "$CONFIG_PATH" &&
        ! grep -Eq '^[[:space:]]*service_tier[[:space:]]*=' "$CONFIG_PATH" &&
        ! grep -Eq '^[[:space:]]*model_catalog_json[[:space:]]*=' "$CONFIG_PATH"; then
        printf 'Codex provider config: configured for native-catalog mode\n'
    elif [ "$MODE" = 'custom-endpoint' ] && [ -f "$CONFIG_PATH" ] &&
        grep -Eq '^[[:space:]]*model_provider[[:space:]]*=[[:space:]]*"codex"' "$CONFIG_PATH" &&
        grep -Eq '^[[:space:]]*model_catalog_json[[:space:]]*=' "$CONFIG_PATH" &&
        awk '/^[[:space:]]*\[model_providers\.codex\][[:space:]]*$/ { provider=1; next } /^[[:space:]]*\[/ { provider=0 } provider && /^[[:space:]]*name[[:space:]]*=[[:space:]]*"openai"/ { name=1 } END { exit !name }' "$CONFIG_PATH" &&
        grep -Eq '^[[:space:]]*env_key[[:space:]]*=[[:space:]]*"CODEX_API_KEY"' "$CONFIG_PATH"; then
        printf 'Codex provider config: configured\n'
    else
        printf 'Codex provider config: missing or inconsistent\n'
        doctor_ok=0
    fi

    if [ "$doctor_ok" -eq 1 ]; then
        printf 'Diagnosis: environment and Codex config are aligned.\n'
        printf 'If the endpoint still reports invalid_api_key, close and reopen Codex, then restart your device if needed.\n'
        printf 'If the error persists after restarting, rerun the installer and enter a valid key instead of keeping the existing one.\n'
        return 0
    fi

    printf 'Diagnosis: rerun the installer, then open a new terminal or source %s once.\n' "$(shell_quote "$ENV_FILE_PATH")"
    return 1
}

if [ "$DOCTOR_MODE" -eq 1 ]; then
    if [ "$MODE_SET" -eq 0 ] && [ -f "$STATE_PATH" ]; then
        MODE="$(state_get mode)"
        case "$MODE" in
            account|custom-endpoint) ;;
            *) MODE='custom-endpoint' ;;
        esac
    elif [ "$MODE_SET" -eq 0 ]; then
        MODE='custom-endpoint'
    fi
    if run_doctor; then
        exit 0
    fi
    exit 1
fi

if [ "$MODE_SET" -eq 0 ]; then
    MODE="$(read_install_mode)"
fi
if [ "$MODE" = 'account' ]; then
    PROVIDER_ID='codex'
    PROVIDER_NAME='openai'
else
    PROVIDER_ID='codex'
    PROVIDER_NAME='openai'
fi

if [ "$MODE" = 'custom-endpoint' ] && [ -f "$BUNDLED_CATALOG_PATH" ]; then
    CATALOG_SOURCE_PATH="$BUNDLED_CATALOG_PATH"
elif [ "$MODE" = 'custom-endpoint' ] && [ -f "$LEGACY_FALLBACK_PATH" ]; then
    CATALOG_SOURCE_PATH="$LEGACY_FALLBACK_PATH"
elif [ "$MODE" = 'custom-endpoint' ]; then
    die "Missing $TARGET_CATALOG_NAME beside the installer and no legacy fallback exists in $CODEX_HOME_PATH."
fi

if [ "$MODE" = 'custom-endpoint' ]; then
    [ -s "$CATALOG_SOURCE_PATH" ] || die "Catalog is empty: $CATALOG_SOURCE_PATH"
    grep -q '"models"' "$CATALOG_SOURCE_PATH" || die "Catalog does not contain a models field: $CATALOG_SOURCE_PATH"
fi

EXISTING_API_KEY="${CODEX_API_KEY:-}"
if [ "$NON_INTERACTIVE" -eq 1 ]; then
    ENDPOINT="$DEFAULT_ENDPOINT"
    API_KEY="$(read_api_key "$EXISTING_API_KEY")"
    MODEL="$DEFAULT_MODEL"
    MODEL_DISPLAY_NAME=''
    EFFORT="$DEFAULT_EFFORT"
else
    ENDPOINT="$(read_with_default 'Endpoint' "$DEFAULT_ENDPOINT")"
    API_KEY="$(read_api_key "$EXISTING_API_KEY")"
    MODEL="$(read_with_default 'Model' "$DEFAULT_MODEL")"
    if [ "$MODE" = 'custom-endpoint' ] && catalog_has_model "$CATALOG_SOURCE_PATH" "$MODEL"; then
        MODEL_DISPLAY_NAME=''
    elif [ "$MODE" = 'account' ]; then
        MODEL_DISPLAY_NAME=''
    else
        MODEL_DISPLAY_NAME="$(read_with_default 'Model display name' "$MODEL")"
    fi
    EFFORT="$(read_with_default 'Reasoning effort' "$DEFAULT_EFFORT")"
    if [ "$MODE" = 'account' ] && [ "$FETCH_MODELS" -eq 0 ]; then
        printf 'Fetch the model list from the API? [y/N]: ' >&2
        IFS= read -r fetch_answer || die 'Could not read the fetch-models answer.'
        case "$fetch_answer" in
            y|Y|yes|YES|Yes|1) FETCH_MODELS=1 ;;
        esac
    fi
    if [ "$MODE" = 'account' ] && [ "$FETCH_MODELS" -eq 1 ] && [ "$CONTEXT_WINDOW_SET" -eq 0 ]; then
        printf 'Context window override [Enter = use the value the endpoint reports, e.g. 128000]: ' >&2
        IFS= read -r CONTEXT_WINDOW || die 'Could not read the context window.'
        CONTEXT_WINDOW="$(trim_api_key "$CONTEXT_WINDOW")"
        if [ -n "$CONTEXT_WINDOW" ]; then
            case "$CONTEXT_WINDOW" in
                *[!0-9]*) die 'Context window must be a positive integer.' ;;
            esac
            [ "$CONTEXT_WINDOW" -gt 0 ] 2>/dev/null || die 'Context window must be a positive integer.'
            CONTEXT_WINDOW_SET=1
        fi
    fi
fi

case "$ENDPOINT" in
    http://*|https://*)
        ;;
    *)
        die 'Endpoint must be an absolute HTTP or HTTPS URL.'
        ;;
esac
case "$ENDPOINT" in
    *[[:space:]]*)
        die 'Endpoint cannot contain whitespace.'
        ;;
esac
case "$API_KEY" in
    *$'\n'*|*$'\r'*)
        die 'API key cannot contain a newline.'
        ;;
esac
[ -n "$MODEL" ] || die 'Model cannot be empty.'
[ -n "$EFFORT" ] || die 'Reasoning effort cannot be empty.'

mkdir -p "$CODEX_HOME_PATH"

if [ -f "$STATE_PATH" ]; then
    [ "$(state_get schema_version)" = '1' ] || die "Unsupported install state: $STATE_PATH"
    [ -d "$BACKUP_DIRECTORY" ] || die "Backup directory is missing: $BACKUP_DIRECTORY"
    CONFIG_EXISTED="$(state_get config_existed)"
    CATALOG_EXISTED="$(state_get catalog_existed)"
    ENV_FILE_EXISTED="$(state_get env_file_existed)"
    SHELL_PROFILE_EXISTED="$(state_get shell_profile_existed)"
    SHELL_PROFILE_PATH="$(state_get shell_profile_path)"
    DESIRED_SHELL_PROFILE_PATH="$(choose_shell_profile)"
    if [ "$SHELL_PROFILE_PATH" != "$DESIRED_SHELL_PROFILE_PATH" ]; then
        if [ -f "$DESIRED_SHELL_PROFILE_PATH" ] && grep -Fq "$PROFILE_BEGIN" "$DESIRED_SHELL_PROFILE_PATH"; then
            die "A managed Codex endpoint block already exists in $DESIRED_SHELL_PROFILE_PATH."
        fi
        remove_shell_profile_block "$SHELL_PROFILE_PATH" "$SHELL_PROFILE_EXISTED"
        SHELL_PROFILE_PATH="$DESIRED_SHELL_PROFILE_PATH"
        SHELL_PROFILE_EXISTED=0
        if [ -f "$SHELL_PROFILE_PATH" ]; then
            SHELL_PROFILE_EXISTED=1
        fi
    fi
else
    SHELL_PROFILE_PATH="$(choose_shell_profile)"
    case "$SHELL_PROFILE_PATH" in
        *$'\n'*)
            die 'Shell profile path contains a newline.'
            ;;
    esac
    if [ -f "$SHELL_PROFILE_PATH" ] && grep -Fq "$PROFILE_BEGIN" "$SHELL_PROFILE_PATH"; then
        die "A managed Codex endpoint block already exists in $SHELL_PROFILE_PATH but no install state was found."
    fi

    mkdir "$BACKUP_DIRECTORY"
    chmod 700 "$BACKUP_DIRECTORY"

    CONFIG_EXISTED=0
    if [ -f "$CONFIG_PATH" ]; then
        CONFIG_EXISTED=1
        cp -p "$CONFIG_PATH" "$BACKUP_DIRECTORY/config.toml.original"
    fi

    CATALOG_EXISTED=0
    if [ -f "$TARGET_CATALOG_PATH" ]; then
        CATALOG_EXISTED=1
        cp -p "$TARGET_CATALOG_PATH" "$BACKUP_DIRECTORY/$TARGET_CATALOG_NAME.original"
    fi

    ENV_FILE_EXISTED=0
    if [ -f "$ENV_FILE_PATH" ]; then
        ENV_FILE_EXISTED=1
        cp -p "$ENV_FILE_PATH" "$BACKUP_DIRECTORY/$ENV_FILE_NAME.original"
    fi

    SHELL_PROFILE_EXISTED=0
    if [ -f "$SHELL_PROFILE_PATH" ]; then
        SHELL_PROFILE_EXISTED=1
    fi

    INSTALLED_CONFIG_SHA256=''
    INSTALLED_CATALOG_SHA256=''
    INSTALLED_ENV_SHA256=''
    write_state
fi

if [ "$MODE" = 'account' ]; then
    remove_top_level_key 'model_catalog_json'
    remove_top_level_key 'service_tier'
    remove_provider_table 'CODEX'
else
    remove_provider_table 'CODEX'
fi
write_config
# Keep long or slow streams from tripping "Reconnecting n/5": more retries and a 10 minute idle timeout.
set_table_key "model_providers.$PROVIDER_ID" 'request_max_retries' '6'
set_table_key "model_providers.$PROVIDER_ID" 'stream_max_retries' '10'
set_table_key "model_providers.$PROVIDER_ID" 'stream_idle_timeout_ms' '600000'
if [ "$MODE" = 'account' ]; then
    if [ "$FETCH_MODELS" -eq 1 ]; then
        set_table_key 'features' 'api_key_model_discovery' 'true'
    else
        set_table_key 'features' 'api_key_model_discovery' 'false'
    fi
else
    remove_table_key 'features' 'api_key_model_discovery'
fi

if [ "$MODE" = 'custom-endpoint' ]; then
    catalog_temporary_path="$(mktemp "$CODEX_HOME_PATH/.catalog.XXXXXX")"
    cp "$CATALOG_SOURCE_PATH" "$catalog_temporary_path"
    if [ -n "$MODEL_DISPLAY_NAME" ]; then
        add_custom_catalog_model "$catalog_temporary_path" "$MODEL" "$MODEL_DISPLAY_NAME"
    fi
    mv -f "$catalog_temporary_path" "$TARGET_CATALOG_PATH"
fi

write_environment_file
write_shell_profile_block

export CODEX_BASE_URL="$ENDPOINT"
export CODEX_API_KEY="$API_KEY"
export CODEX_MODEL="$MODEL"
export CODEX_REASONING_EFFORT="$EFFORT"

INSTALLED_CONFIG_SHA256="$(sha256_file "$CONFIG_PATH")"
if [ -f "$TARGET_CATALOG_PATH" ]; then
    INSTALLED_CATALOG_SHA256="$(sha256_file "$TARGET_CATALOG_PATH")"
else
    INSTALLED_CATALOG_SHA256=''
fi
INSTALLED_ENV_SHA256="$(sha256_file "$ENV_FILE_PATH")"
write_state

if [ "$MODE" = 'account' ]; then
    printf '\nCodex native-catalog custom endpoint installation completed.\n'
    printf 'Codex/OpenAI login was not checked by the installer.\n'
else
    printf '\nCodex custom endpoint installation completed.\n'
fi
printf 'Config:  %s\n' "$CONFIG_PATH"
if [ "$MODE" = 'custom-endpoint' ]; then
    printf 'Catalog: %s\n' "$TARGET_CATALOG_PATH"
else
    printf 'Catalog: native Codex catalog (local override not used)\n'
fi
printf 'Environment file: %s\n' "$ENV_FILE_PATH"
printf 'Shell profile: %s\n' "$SHELL_PROFILE_PATH"
printf 'API key stored: %s characters (value hidden)\n' "${#API_KEY}"
printf 'Every new terminal will load these variables automatically.\n'
printf 'For this already-open terminal only, run once: source %s\n' "$(shell_quote "$ENV_FILE_PATH")"
printf 'If authentication fails, run: %s --doctor\n' "$(shell_quote "$0")"
printf 'To apply these changes, restart your device before using Codex.\n'
