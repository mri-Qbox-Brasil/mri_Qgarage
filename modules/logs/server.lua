--- Discord logs by category; the URLs live in data/settings.json and never leave the server

local COLORS <const> = {
    garage = 0x3B82F6,
    economy = 0x22C55E,
    impound = 0xF59E0B,
    admin = 0xEF4444,
    parking = 0x8B5CF6,
}

local SEND_GAP <const> = 600 -- Discord allows 5 messages per 2 s on one webhook
local queue = {}
local sending = false

local function flush()
    if sending then return end
    sending = true
    CreateThread(function()
        while #queue > 0 do
            local item = table.remove(queue, 1)
            PerformHttpRequest(item.url, function(status)
                if status >= 400 then lib.print.warn(('discord log answered %s'):format(status)) end
            end, 'POST', json.encode(item.body), { ['Content-Type'] = 'application/json' })
            Wait(SEND_GAP)
        end
        sending = false
    end)
end

--- Who did it, as Discord shows it
---@param src number?
local function who(src)
    if not src or src <= 0 then return locale('logs.console') end
    return ('%s (%s) [%s]'):format(fw.getName(src) or GetPlayerName(src) or '?', fw.getIdentifier(src) or '?', src)
end

---@param category 'garage'|'economy'|'impound'|'admin'|'parking'
---@param key string locale key under logs.
---@param src number? player who did it
---@param fields {[1]: string, [2]: any}[]? ordered {locale key under logs.field., value}
function QG.log(category, key, src, fields)
    local logs = QG.settings.get('logs')
    local cat = logs.categories[category]
    if not cat or not cat.enabled then return end
    local url = cat.url ~= '' and cat.url or logs.url
    if not url:match('^https://') then return end

    local embedFields = { { name = locale('logs.field.player'), value = who(src), inline = false } }
    for _, f in ipairs(fields or {}) do
        embedFields[#embedFields + 1] = { name = locale('logs.field.' .. f[1]), value = tostring(f[2]), inline = true }
    end

    queue[#queue + 1] = {
        url = url,
        body = {
            username = 'mri_Qgarage',
            embeds = { {
                title = locale('logs.' .. key),
                color = COLORS[category],
                fields = embedFields,
                timestamp = os.date('!%Y-%m-%dT%H:%M:%SZ'),
            } },
        },
    }
    flush()
end

--- Panel button: one test message per enabled category, so the admin sees where each one lands
lib.callback.register('mri_Qgarage:cb_server:testLogs', function(source)
    if not isGarageAdmin(source) then return false end
    for category, cat in pairs(QG.settings.get('logs').categories) do
        if cat.enabled then QG.log(category, 'test', source, { { 'category', locale('logs.category.' .. category) } }) end
    end
    return true
end)
