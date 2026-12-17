-- version: 1.0.2
-- Autor: Tenshy
-- Descrição: Divide linhas longas de legenda em partes menores de forma inteligente, mantendo o limite ideal de caracteres por segundo (CPS) e legibilidade.

function tensho_splitlines_gui(subs, sel, ADD, ADP, ak)
    local split_gui = {
        {class="label", label=T("sp_title"), x=0, y=0, width=2},
        {class="label", label=T("sp_mode"), x=0, y=1},
        {class="dropdown", name="mode", items={T("sp_char"), T("sp_word")}, value=T("sp_char"), x=1, y=1, width=6},
    }

    if tensho_add_hints then tensho_add_hints(split_gui, "sp") end
    local btn, res_s = ADD(split_gui, {T("btn_apply"), T("btn_back"), T("btn_help"), T("btn_cancel")}, {ok=T("btn_apply"), cancel=T("btn_cancel")})
    if btn == T("btn_back") then return "BACK" end
    if btn == T("btn_help") then abrir_help("split"); return tensho_splitlines_gui(subs, sel, ADD, ADP, ak) end
    if btn ~= T("btn_apply") then return sel end

    local new_subs_indices = {}

    local resx, resy
    for i = 1, #subs do
        local l = subs[i]
        if l.class == "info" then
            if l.key == "PlayResX" then resx = tonumber(l.value) end
            if l.key == "PlayResY" then resy = tonumber(l.value) end
        elseif l.class == "dialogue" then break end
    end
    resx = resx or 1920; resy = resy or 1080

    for i = #sel, 1, -1 do
        local idx = sel[i]
        local line = subs[idx]
        local style = stylechk(subs, line.style)
        if not style then goto next_split end

        -- 1. TOKENIZAÇÃO (Mantém tags e caracteres)
        local STAG = "^{\\[^}]-}"
        local initial_tags = line.text:match(STAG) or ""
        local text_to_process = line.text:gsub(STAG, ""):gsub("\\N", " ")
        
        local tokens = {}
        local temp_text = text_to_process
        local current_tags = ""
        while temp_text ~= "" do
            local tag_match = temp_text:match("^(%b{})")
            if tag_match then
                current_tags = current_tags .. tag_match
                temp_text = temp_text:sub(#tag_match + 1)
            else
                local char_match = re.find(temp_text, ".")
                if char_match and #char_match > 0 then
                    table.insert(tokens, {char = char_match[1].str, tags = current_tags})
                    current_tags = ""
                    temp_text = temp_text:sub(char_match[1].last + 1)
                else temp_text = "" end
            end
        end

        -- 2. CALCULO DE POSIÇÃO
        local align = tonumber(line.text:match("\\an(%d)") or style.align) or 2
        local px, py = line.text:match("\\pos%(%s*([%d%.%-]+)%s*,%s*([%d%.%-]+)%s*%)")
        local orig_x, orig_y = tonumber(px), tonumber(py)
        if not orig_x or not orig_y then
            -- Sem \pos: posição padrão do Aegisub pelo alinhamento e margens
            local ml = (line.margin_l or 0) > 0 and line.margin_l or (style.margin_l or 0)
            local mr = (line.margin_r or 0) > 0 and line.margin_r or (style.margin_r or 0)
            local mv = (line.margin_t or 0) > 0 and line.margin_t or (style.margin_t or 0)
            if align % 3 == 1 then orig_x = ml
            elseif align % 3 == 0 then orig_x = resx - mr
            else orig_x = ml + (resx - ml - mr) / 2 end
            if align >= 7 then orig_y = mv
            elseif align >= 4 then orig_y = resy / 2
            else orig_y = resy - mv end
        end
        
        -- Calculamos a largura total para alinhar o início
        local text_clean = text_to_process:gsub("{[^}]*}", "")
        local total_w = aegisub.text_extents(style, text_clean)
        local start_x = (align % 3 == 1) and orig_x or (align % 3 == 2) and (orig_x - total_w / 2) or (orig_x - total_w)

        -- 3. SPLIT POR CARACTERE OU PALAVRA
        local elements = {}
        if res_s.mode == T("sp_char") then
            for _, t in ipairs(tokens) do table.insert(elements, {t}) end
        else
            local buffer = {}
            for _, t in ipairs(tokens) do
                table.insert(buffer, t)
                if t.char:match("%s") then
                    table.insert(elements, buffer); buffer = {}
                end
            end
            if #buffer > 0 then table.insert(elements, buffer) end
        end

        -- 4. CRIAÇÃO DAS NOVAS LINHAS
        local current_x_offset = 0
        local inserted_count = 0

        -- Limpa o POS original das tags iniciais para não conflitar
        local clean_initial = initial_tags:gsub("\\pos%([^%)]-%)", "")

        for _, group in ipairs(elements) do
            local group_text = ""
            -- RECONSTRUÇÃO CORRETA: Mantemos as tags coladas em cada caractere
            local group_content = ""
            for _, t in ipairs(group) do 
                group_content = group_content .. t.tags .. t.char 
                group_text = group_text .. t.char
            end
            
            local group_w = aegisub.text_extents(style, group_text)
            if group_w == 0 then group_w = (style.fontsize * 0.6) * #group_text end 
            
            local posX
            if align % 3 == 1 then posX = start_x + current_x_offset
            elseif align % 3 == 2 then posX = start_x + current_x_offset + (group_w / 2)
            else posX = start_x + current_x_offset + group_w end
            
            local new_line = table.copy(line)
            
            -- O segredo: unimos as tags iniciais + a posição + o conteúdo que já tem as tags de gradiente intercaladas
            new_line.text = string.format("%s{\\pos(%.1f,%.1f)}%s", clean_initial, posX, orig_y, group_content)
            new_line.effect = "Split"
            
            subs.insert(idx + inserted_count + 1, new_line)
            table.insert(new_subs_indices, idx + inserted_count + 1)
            inserted_count = inserted_count + 1
            
            current_x_offset = current_x_offset + group_w
        end

        line.comment = true
        subs[idx] = line
        ::next_split::
    end
    return new_subs_indices
end
