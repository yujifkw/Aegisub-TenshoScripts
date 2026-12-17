-- TenshoScripts.lua (Free Version)

script_name = "-TenshoScripts (Free)"
script_description = "A suite of automation tools for subtitles."
script_author = "Tenshy (@otenshy)"
script_version = "2.6.1"
script_free = true
script_namespace = "tenshy.TenshoScripts" 
script_language = "en"

-- Comandos sem janela de console: CreateProcess + CREATE_NO_WINDOW via FFI (cai para io.popen/os.execute se o FFI faltar)
local ts_ffi_ok, ts_ffi = pcall(require, "ffi")
local ts_hidden_ready = false
if ts_ffi_ok then
    ts_hidden_ready = pcall(function()
        ts_ffi.cdef[[
            typedef struct { unsigned long cb; char *lpReserved; char *lpDesktop; char *lpTitle;
                unsigned long dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
                unsigned short wShowWindow, cbReserved2; unsigned char *lpReserved2;
                void *hStdInput, *hStdOutput, *hStdError; } TS_STARTUPINFOA;
            typedef struct { void *hProcess; void *hThread; unsigned long dwProcessId; unsigned long dwThreadId; } TS_PROCESS_INFORMATION;
            int CreateProcessA(const char *app, char *cmd, void *pa, void *ta, int inherit, unsigned long flags,
                void *env, const char *cwd, TS_STARTUPINFOA *si, TS_PROCESS_INFORMATION *pi);
            unsigned long WaitForSingleObject(void *h, unsigned long ms);
            int CloseHandle(void *h);
        ]]
        local _ = ts_ffi.C.CreateProcessA
    end)
end

local ts_hidden_seq = 0

-- Roda um comando do cmd sem mostrar janela e espera terminar. Retorna true se conseguiu iniciar.
function tensho_hidden_run(cmd)
    if ts_hidden_ready then
        local ok, started = pcall(function()
            local line = 'cmd /s /c "' .. cmd .. '"'
            local buf = ts_ffi.new("char[?]", #line + 1)
            ts_ffi.copy(buf, line)
            local si = ts_ffi.new("TS_STARTUPINFOA")
            si.cb = ts_ffi.sizeof(si)
            si.dwFlags = 1 -- STARTF_USESHOWWINDOW
            si.wShowWindow = 0 -- SW_HIDE
            local pi = ts_ffi.new("TS_PROCESS_INFORMATION")
            if ts_ffi.C.CreateProcessA(nil, buf, nil, nil, 0, 0x08000000, nil, nil, si, pi) == 0 then return false end
            ts_ffi.C.WaitForSingleObject(pi.hProcess, 0xFFFFFFFF)
            ts_ffi.C.CloseHandle(pi.hProcess)
            ts_ffi.C.CloseHandle(pi.hThread)
            return true
        end)
        if ok and started then return true end
    end
    os.execute(cmd)
    return false
end

-- Alguns comandos (ex.: wmic) gravam UTF-16 quando a saída vai para arquivo: converte para UTF-8,
-- senão o texto vem cheio de bytes nulos (que cortam o ID da máquina e os comandos montados com ele)
local function ts_from_utf16(r)
    if r:sub(1, 2) == "\255\254" then
        r = r:sub(3)
    elseif not (#r >= 2 and r:byte(2) == 0) then
        return r
    end
    local out = {}
    for i = 1, #r - 1, 2 do
        local c = r:byte(i) + r:byte(i + 1) * 256
        if c < 0x80 then out[#out + 1] = string.char(c)
        elseif c < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64)
        else out[#out + 1] = string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64) end
    end
    return table.concat(out)
end

-- Roda um comando sem janela e devolve o que ele escreveu na saída padrão
function tensho_hidden_read(cmd)
    if ts_hidden_ready then
        ts_hidden_seq = ts_hidden_seq + 1
        local out = aegisub.decode_path("?temp") .. "\\tensho_out_" .. ts_hidden_seq .. ".txt"
        os.remove(out)
        tensho_hidden_run('(' .. cmd .. ') > "' .. out .. '" 2>nul')
        local f = io.open(out, "rb")
        if f then
            local r = f:read("*a") or ""
            f:close()
            os.remove(out)
            return ts_from_utf16(r)
        end
    end
    local h = io.popen(cmd)
    local r = h and h:read("*a") or ""
    if h then h:close() end
    return ts_from_utf16(r)
end

re = nil
local setup_warnings = {}

local re_ok
re_ok, re = pcall(require, "aegisub.re")
if not re_ok then
    table.insert(setup_warnings, "ERRO: Falha ao carregar 'aegisub.re'.")
end

-- =========================================================================
-- CONFIGURAÇÕES GLOBAIS E CAMINHOS
-- =========================================================================
tensho_cfg = {
    lang = "en",
    alpha_100 = false,
    auto_update = true,
    last_tool = "Fadeworks"
}

local user_path = aegisub.decode_path("?user")
local local_dir = user_path .. "\\TenshoScripts\\"

-- Modo Edition: o loader roda dentro do Aegisub Tensho Edition (o instalador cria o marcador tensho-edition.json em ?data)
local function ts_file_exists(path)
    local f = io.open(path, "r")
    if f then f:close() return true end
    return false
end
local data_path = aegisub.decode_path("?data")
TENSHO_EDITION = ts_file_exists(data_path .. "\\tensho-edition.json")
-- No Edition os módulos vêm instalados junto do Mod (se a pasta existir); senão continua em ?user
local edition_modules = false
if TENSHO_EDITION and ts_file_exists(data_path .. "\\automation\\tensho\\core\\i18n.lua") then
    local_dir = data_path .. "\\automation\\tensho\\"
    edition_modules = true
end
local cfg_path = user_path .. "\\tensho_global.conf"
local local_versions_file = local_dir .. "tensho_versions.conf"
local github_raw_base = "https://raw.githubusercontent.com/yujifkw/Aegisub-TenshoScripts/modificacoes/"

local function load_global_config()
    local file = io.open(cfg_path, "r")
    if file then
        local content = file:read("*all")
        io.close(file)
        for line in content:gmatch("[^\r\n]+") do
            local key, val = line:match("^([^:]+):(.*)$")
            if key and val then
                if val == "true" then tensho_cfg[key] = true
                elseif val == "false" then tensho_cfg[key] = false
                else tensho_cfg[key] = val end
            end
        end
        script_language = tensho_cfg.lang
    end
end
load_global_config()

local function save_global_config()
    local file = io.open(cfg_path, "w")
    if file then
        for k, v in pairs(tensho_cfg) do
            file:write(k .. ":" .. tostring(v) .. "\n")
        end
        file:close()
    end
end

-- =========================================================================
-- GERENCIADOR DE MÓDULOS E SESSÃO
-- =========================================================================
local modules_to_sync = {
    "core/i18n.lua", "core/globals.lua",
    "functions/tensho_fadeworks.lua", "functions/tensho_gradient.lua",
    "functions/tensho_fixlines.lua", "functions/tensho_splitlines.lua",
    "functions/tensho_ytktfade.lua", "functions/tensho_flashes.lua",
    "functions/tensho_transform.lua", "functions/tensho_textfx.lua",
    "functions/tensho_counter.lua", "functions/tensho_shake.lua",
    "functions/tensho_colortrack.lua"
}

local session_initialized = false

local function ensure_dir_exists(path)
    tensho_hidden_run('if not exist "' .. path .. '" mkdir "' .. path .. '"')
end

local function get_local_versions()
    local v = {}
    local f = io.open(local_versions_file, "r")
    if f then
        for line in f:lines() do
            local mod, ver = line:match("^(.-)=(.+)$")
            if mod and ver then v[mod] = ver end
        end
        f:close()
    end
    return v
end

local function save_local_versions(v)
    local f = io.open(local_versions_file, "w")
    if f then
        for mod, ver in pairs(v) do f:write(mod .. "=" .. ver .. "\n") end
        f:close()
    end
end

local function carregar_modulos_locais()
    local compiler = loadstring or load
    for _, mod in ipairs(modules_to_sync) do
        local mod_path = local_dir .. mod:gsub("/", "\\")
        local f = io.open(mod_path, "r")
        if f then
            local content = f:read("*all")
            f:close()
            local chunk = compiler(content, mod)
            if chunk then pcall(chunk) end
        end
    end
end

local function perform_downloads(mod_list, remote_versions)
    ensure_dir_exists(local_dir .. "core")
    ensure_dir_exists(local_dir .. "functions")
    local local_versions = get_local_versions()
    for _, mod in ipairs(mod_list) do
        local target = local_dir .. mod:gsub("/", "\\")
        local url = github_raw_base .. mod
        tensho_hidden_run(string.format('curl -s -f -o "%s" "%s"', target, url))
        local_versions[mod] = (remote_versions and remote_versions[mod]) or "1.0.0"
    end
    save_local_versions(local_versions)
end

-- =====================================================================
-- FUNÇÕES DE CONFIGURAÇÃO (GUI)
-- =====================================================================
function tensho_settings_gui(ADD)
    local lang_value = (tensho_cfg.lang == "pt") and T("lang_pt") or T("lang_en")
    local alpha_val = tensho_cfg.alpha_100 and T("cfg_alpha_100") or T("cfg_alpha_hex")
    
    local cfg_gui = {
        {class="label", label=T("cfg_title"), x=0, y=0, width=2},
        {class="label", label=T("cfg_lang"), x=0, y=2},
        {class="dropdown", name="cfg_lang", items={T("lang_pt"), T("lang_en")}, value=lang_value, x=1, y=2},
        {class="label", label=T("cfg_alpha"), x=0, y=3},
        {class="dropdown", name="cfg_alpha", items={T("cfg_alpha_100"), T("cfg_alpha_hex")}, value=alpha_val, x=1, y=3},
        TENSHO_EDITION and {class="label", label=T("cfg_update_edition"), x=0, y=4, width=2}
            or {class="checkbox", name="cfg_update", label=T("cfg_update"), value=tensho_cfg.auto_update, x=0, y=4, width=2},
    }

    if tensho_add_hints then tensho_add_hints(cfg_gui, "cfg") end
    local btn, res = ADD(cfg_gui, {T("btn_save"), T("btn_cancel")}, {ok=T("btn_save"), cancel=T("btn_cancel")})
    if btn == T("btn_save") then
        tensho_cfg.alpha_100 = (res.cfg_alpha == T("cfg_alpha_100"))
        if not TENSHO_EDITION then tensho_cfg.auto_update = res.cfg_update end
        tensho_cfg.lang = (res.cfg_lang == T("lang_pt")) and "pt" or "en"
        script_language = tensho_cfg.lang
        save_global_config()
    end
end

-- =========================================================================
-- FALLBACK DE TRADUÇÃO
-- =========================================================================
if not _G.T then
    _G.T = function(key)
        local lang = script_language or "en"
        local dict = {
            en = { 
                master_title = "TenshoScripts v", btn_exec = "Execute", btn_settings = "Settings", btn_cancel = "Cancel", 
                lang_pt = "Português", lang_en = "English", cfg_title = "TenshoScripts Configuration", cfg_lang = "Language:", 
                cfg_alpha = "Alpha Mode:", cfg_alpha_100 = "0 to 100%", cfg_alpha_hex = "Hexadecimal", cfg_update = "Check updates on startup", 
                btn_save = "Save", tool_fade = "Fadeworks", tool_grad = "Gradient", tool_flash = "Flashes", tool_trans = "Transform", 
                tool_textfx = "TextFX", tool_counter = "Counter", tool_shake = "Shake", tool_ctrack = "Color Tracker", 
                tool_ytkt = "YouTube Karaoke Fade", tool_split = "Split Lines", tool_fix = "Fix Lines",
                -- Novos textos de Download/Update
                msg_missing = "%d dependencies are missing for TenshoScripts to work.\nDo you want to download them now?",
                btn_download = "Download",
                msg_updates = "There are %d modules with updates available.\nDo you want to download the new features?",
                btn_down_upd = "Download Updates",
                btn_ignore = "Ignore"
            },
            pt = { 
                master_title = "TenshoScripts v", btn_exec = "Executar", btn_settings = "Configurações", btn_cancel = "Cancelar", 
                lang_pt = "Português", lang_en = "English", cfg_title = "Configurações do TenshoScripts", cfg_lang = "Idioma:", 
                cfg_alpha = "Modo Alpha:", cfg_alpha_100 = "0 a 100%", cfg_alpha_hex = "Hexadecimal", cfg_update = "Buscar atualizações ao iniciar", 
                btn_save = "Salvar", tool_fade = "Fadeworks", tool_grad = "Gradiente", tool_flash = "Flashes", tool_trans = "Transformar", 
                tool_textfx = "TextFX", tool_counter = "Contador", tool_shake = "Shake", tool_ctrack = "Color Tracker", 
                tool_ytkt = "YouTube Karaoke Fade", tool_split = "Dividir Linhas", tool_fix = "Consertar Linhas",
                -- Novos textos de Download/Update
                msg_missing = "Faltam %d dependências para o TenshoScripts funcionar.\nDeseja fazer o download agora?",
                btn_download = "Baixar",
                msg_updates = "Existem %d módulos com atualizações disponíveis.\nDeseja baixar as novas funções?",
                btn_down_upd = "Baixar Updates",
                btn_ignore = "Ignorar"
            }
        }
        if dict[lang] and dict[lang][key] then return dict[lang][key] end
        return key
    end
end

-- =========================================================================
-- TABELA ÚNICA DE FERRAMENTAS
-- =========================================================================
-- "macro" é o nome fixo (em inglês, não traduzir) da macro de cada ferramenta: o atalho do Aegisub fica preso a esse nome
local MENU_PREFIX = "TenshoScripts (Free)/"
local TENSHO_TOOLS = {
    { id = "fadeworks",  key = "tool_fade", macro = "Fadeworks", fn = "tensho_fadeworks_gui" },
    { id = "gradient",   key = "tool_grad", macro = "Gradient", fn = "tensho_gradient_gui" },
    { id = "flashes",    key = "tool_flash", macro = "Flashes", fn = "tensho_flashes_gui" },
    { id = "transform",  key = "tool_trans", macro = "Transform", fn = "tensho_transform_gui" },
    { id = "textfx",     key = "tool_textfx", macro = "Text and Font FX", fn = "tensho_textfx_gui" },
    { id = "counter",    key = "tool_counter", macro = "Counter", fn = "tensho_counter_gui" },
    { id = "shake",      key = "tool_shake", macro = "Shake", fn = "tensho_shake_gui" },
    { id = "colortrack", key = "tool_ctrack", macro = "Color Tracker", fn = "tensho_colortrack_gui" },
    { id = "ytkt",       key = "tool_ytkt", macro = "YtktFade", fn = "tensho_ytkt_fade_gui" },
    { id = "splitlines", key = "tool_split", macro = "Split Lines", fn = "tensho_splitlines_gui" },
    { id = "fixlines",   key = "tool_fix", macro = "Fix Lines", fn = "tensho_fixlines_gui" },
}

-- Ferramentas disponíveis nesta edição, na ordem do menu
local function tensho_active_tools()
    local list = {}
    for _, t in ipairs(TENSHO_TOOLS) do
        table.insert(list, t)
    end
    return list
end

-- Procura a ferramenta pelo texto traduzido escolhido no dropdown
local function tensho_find_tool(label)
    for _, t in ipairs(tensho_active_tools()) do
        if T(t.key) == label then return t end
    end
    return nil
end

local function tensho_tool_error(ADD)
    ADD({{class="label", label="Erro: A ferramenta selecionada não foi carregada corretamente."}}, {"OK"})
end

-- A global da função é resolvida na hora, porque os módulos carregam depois
local function tensho_exec_tool(tool, subs, sel, ADD, ADP, ak)
    local fn = _G[tool.fn]
    if fn then return fn(subs, sel, ADD, ADP, ak) end
    tensho_tool_error(ADD)
    return nil
end

-- ==================================================================================================================================
-- MACRO PRINCIPAL E LÓGICA DE INSTALAÇÃO GUI
-- ==================================================================================================================================
local function setup_session(ADD)
    -- 1. Verifica Modulos Faltando Fisicamente
    local missing = {}
    -- No Edition os módulos vêm instalados com o Mod: não há o que baixar
    if not edition_modules then
        for _, mod in ipairs(modules_to_sync) do
            local f = io.open(local_dir .. mod:gsub("/", "\\"), "r")
            if not f then table.insert(missing, mod) else f:close() end
        end
    end

    if #missing > 0 then
        local msg = string.format(T("msg_missing"), #missing)
        local btn = ADD({{class="label", label=msg}}, {T("btn_download"), T("btn_cancel")})
        if btn == T("btn_download") then perform_downloads(missing, nil) else return false end
    end

    -- 2. Verifica Atualizacoes Se Permitido (no Edition o Mod se atualiza sozinho)
    if tensho_cfg.auto_update and not TENSHO_EDITION then
        local vers_data = tensho_hidden_read(string.format('curl -s -f "%stensho_versions.txt"', github_raw_base))

        if vers_data ~= "" then
            local remote_versions = {}
            for line in vers_data:gmatch("[^\r\n]+") do
                local mod, ver = line:match("^(.-)=(.+)$")
                if mod and ver then remote_versions[mod] = ver end
            end
            
            local local_versions = get_local_versions()
            local pending = {}
            for _, mod in ipairs(modules_to_sync) do
                if remote_versions[mod] and remote_versions[mod] ~= local_versions[mod] then table.insert(pending, mod) end
            end

            if #pending > 0 then
                local msg = string.format(T("msg_updates"), #pending)
                local btn = ADD({{class="label", label=msg}}, {T("btn_down_upd"), T("btn_ignore")})
                if btn == T("btn_down_upd") then perform_downloads(pending, remote_versions) end
            end
        end
    end

    carregar_modulos_locais()
    session_initialized = true
    return true
end

-- Janela nova do Edition (etapa 2.5): pelo painel lateral e pelas favoritas Alt-1..9 a ferramenta abre no visual do
-- Edition (tensho.ui.display, sem o botão Voltar). Pelo menu Automação continua a janela antiga do Aegisub, com Voltar.
-- A lógica da ferramenta é a mesma: só o ADD que ela recebe muda. Fora do Edition `tensho` não existe.
local function tensho_panel_launch()
    if not (tensho and tensho.ui and tensho.ui.display and tensho.ui.launched_from) then return false end
    local ok, from = pcall(tensho.ui.launched_from)
    return ok and from == "panel"
end

-- ADD (mesma assinatura de aegisub.dialog.display) que abre a janela nova com o título da ferramenta e o id do layout
-- (ui-kit/layouts/<id>.json no Edition; sem layout para esse id, a janela usa o layout automático).
-- 4º argumento opcional da ferramenta (ignorado pelo aegisub.dialog.display): { layout = "<id>" } escolhe o layout de um modo interno.
-- O botão Voltar chega inteiro à janela (`back`): ela o esconde, a não ser que ele seja a aba de um modo (Gradient: Estilos -> Cores).
-- `preview` liga a prévia em loop: a janela pede e tensho.ui.make_preview roda a MESMA função da ferramenta num arquivo de areia
-- (cópia só da linha selecionada), com um ADD falso; o arquivo real e o "Lembrar último" não mudam.
local function tensho_ui_add(tool, subs, sel)
    -- A prévia de cada janela roda a função da própria janela: a aba Estilos do Gradient é outra função (tensho_gradient_styles_gui)
    local function make_preview(layout)
        if not (tensho.ui.make_preview and subs and sel) then return nil end
        return tensho.ui.make_preview(subs, sel, function(sb, sel2, add, ak)
            if layout == "gradient_styles" and tensho_gradient_styles_gui then
                return tensho_gradient_styles_gui(sb, sel2, add, aegisub.decode_path, ak)
            end
            return tensho_exec_tool(tool, sb, sel2, add, aegisub.decode_path, ak)
        end)
    end
    return function(gui, buttons, ids, opts)
        local layout = tool.id
        if type(opts) == "table" and type(opts.layout) == "string" and opts.layout ~= "" then layout = opts.layout end
        local preview = make_preview(layout)
        return tensho.ui.display(gui, buttons, ids, {title = T(tool.key), layout = layout, back = T("btn_back"), preview = preview})
    end
end

-- Executa uma ferramenta direto (macro própria, com bind): mesma sessão e licença do menu mestre
local function tensho_run_tool(tool, subs, sel, act)
    local ADD = aegisub.dialog.display
    local ADP = aegisub.decode_path
    local ak = aegisub.cancel
    local from_panel = tensho_panel_launch()

    if not session_initialized then
        if not setup_session(ADD) then return sel end
    end

    tensho_cfg.last_tool = T(tool.key)

    -- Pelo painel: janela nova (o Voltar fica escondido pela janela); se a ferramenta mesmo assim devolver "BACK", não abre o menu mestre
    local tool_add = from_panel and tensho_ui_add(tool, subs, sel) or ADD
    local res_ferramenta = tensho_exec_tool(tool, subs, sel, tool_add, ADP, ak)
    if res_ferramenta == "BACK" and not from_panel then return mostrar_gui_mestre(subs, sel, act) end
end

function mostrar_gui_mestre(subs, sel, act)
    local ADD = aegisub.dialog.display
    local ADP = aegisub.decode_path
    local ak = aegisub.cancel

    if not session_initialized then
        if not setup_session(ADD) then return sel end
    end

    local menu_ativo = true
    
    while menu_ativo do
        local botoes = {T("btn_exec"), T("btn_settings"), T("btn_cancel")}
        local ferramentas = {}
        for _, t in ipairs(tensho_active_tools()) do table.insert(ferramentas, T(t.key)) end

        local tool_valida = false
        for _, f in ipairs(ferramentas) do
            if f == tensho_cfg.last_tool then tool_valida = true; break end
        end
        if not tool_valida then tensho_cfg.last_tool = ferramentas[1] end


        local main_gui_config = {
            {class="label", x=0, y=0, width=2, label=T("master_title")..script_version.." (Free)"},
            {class="dropdown", name="tool_select", items=ferramentas, value=tensho_cfg.last_tool, x=0, y=1, width=2},
        }

        if tensho_add_hints then tensho_add_hints(main_gui_config, "master") end
        local btn, res_main = ADD(main_gui_config, botoes, {ok=T("btn_exec"), cancel=T("btn_cancel")})

        if btn == T("btn_settings") then
            tensho_settings_gui(ADD)
        elseif btn == T("btn_exec") then
            tensho_cfg.last_tool = res_main.tool_select
            local tool = res_main.tool_select
            local res_ferramenta = nil
            local tool_def = tensho_find_tool(tool)

            -- Chamadas das ferramentas (tabela TENSHO_TOOLS)
            if tool_def then res_ferramenta = tensho_exec_tool(tool_def, subs, sel, ADD, ADP, ak)
            else tensho_tool_error(ADD) end

            if res_ferramenta ~= "BACK" then menu_ativo = false end
        else
            menu_ativo = false
        end
    end
end

aegisub.register_macro(script_name, script_description, mostrar_gui_mestre)

-- Uma macro por ferramenta (para atalho no Aegisub); sem validação, sempre ativa, como o menu mestre
for _, tool in ipairs(tensho_active_tools()) do
    aegisub.register_macro(MENU_PREFIX .. tool.macro, T(tool.key), function(subs, sel, act)
        return tensho_run_tool(tool, subs, sel, act)
    end)
end
