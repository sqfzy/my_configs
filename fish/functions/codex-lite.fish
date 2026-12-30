function codex-lite --description '通过 LiteLLM 启动 Codex'
    set -l codex_state_dir ~/.codex
    if set -q CODEX_HOME[1]
        set codex_state_dir "$CODEX_HOME"
    end
    set -l codex_state_db "$codex_state_dir/state_5.sqlite"

    if test "$argv[1]" = usage
        command uv run --no-project --offline --python '>=3.11' \
            python "$__fish_config_dir/functions/codex-lite-usage.py" "$codex_state_db" $argv[2..-1]
        return
    end

    set -l shared_terminal false
    if __codex_lite_uses_shared_terminal $argv
        set shared_terminal true
    end

    # Codex 会按保存的提供方恢复会话，显式指定 LiteLLM 可拦住跨提供方的 resume。
    set -l codex_args \
        -c (__codex_lite_model_config "$codex_state_db") \
        -c 'model_provider="litellm"'

    # 保留旧脚本对曾将 -a 用作 apply 别名的 Codex CLI 的兼容性。
    while set -q argv[1]
        if test "$argv[1]" = -a; and test "$argv[2]" = never
            set -a codex_args -c 'approval_policy="never"'
            set -e argv[1..2]
        else
            set -a codex_args "$argv[1]"
            set -e argv[1]
        end
    end

    set -lx LITELLM_API_KEY (__codex_lite_api_key)
    or return
    if test "$shared_terminal" = true
        command codex-sessions-mcp terminal $codex_args
    else if test "$XPC_SERVICE_NAME" = com.sqfzy.codex-lite
        # Let launchd own the server process so a reload also releases its socket.
        exec codex $codex_args
    else
        command codex $codex_args
    end
end

function __codex_lite_uses_shared_terminal
    set -l command_name
    set -l skip_value false
    for argument in $argv
        if test "$skip_value" = true
            set skip_value false
            continue
        end
        switch "$argument"
            case --remote '--remote=*' --no-daemon -h --help -V --version
                return 1
            case --
                break
            case -c --config -m --model -p --profile -C --cd -s --sandbox -a --ask-for-approval -i --image --add-dir --enable --disable --local-provider --remote-auth-token-env
                set skip_value true
            case '-*'
                continue
            case '*'
                if not set -q command_name[1]
                    set command_name "$argument"
                end
        end
    end

    # Keep daemon management native: the shared launcher's startup calls back
    # into codex-lite app-server, which must not launch another terminal.
    switch "$command_name"
        case exec e review login logout mcp plugin app-server remote-control app completion update doctor sandbox debug apply a queue archive delete migrate-rollouts migrate-nfs-db unarchive cloud exec-server features help
            return 1
        case '*'
            return 0
    end
end

function __codex_lite_api_key
    /usr/bin/security find-generic-password -a "$USER" -s codex-lite -w
end

function __codex_lite_model_config --argument-names codex_state_db
    # Codex 0.171 把每条会话的模型选择和最近使用时间写入状态库。
    set -l model_config (command sqlite3 -readonly "$codex_state_db" "
        SELECT 'model=' || json_quote(model)
        FROM threads
        WHERE model_provider = 'litellm'
          AND source IN ('cli', 'exec')
          AND model <> ''
        ORDER BY recency_at_ms DESC, updated_at_ms DESC
        LIMIT 1
    " 2>/dev/null)

    if set -q model_config[1]
        printf '%s\n' "$model_config"
    else
        printf '%s\n' 'model="chatgpt-pooled"'
    end
end
