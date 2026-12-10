-- A small JSON codec for the fake runtime: the server sandbox's `json` global (json.encode /
-- json.decode) is the platform's; offline this stands in for it. Plain Lua 5.4.
local J = {}

local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function isArray(t)
    local n = #t
    if n == 0 then return next(t) == nil end
    for k in pairs(t) do if math.type(k) ~= "integer" or k < 1 or k > n then return false end end
    return true
end

local function enc(v, out)
    local t = type(v)
    if t == "nil" then out[#out + 1] = "null"
    elseif t == "boolean" then out[#out + 1] = tostring(v)
    elseif t == "number" then
        assert(v == v and v ~= math.huge and v ~= -math.huge, "json: number is not finite")
        out[#out + 1] = math.type(v) == "integer" and string.format("%d", v) or string.format("%.14g", v)
    elseif t == "string" then
        out[#out + 1] = '"' .. v:gsub('[%c"\\]', function(c) return escapes[c] or string.format("\\u%04x", c:byte()) end) .. '"'
    elseif t == "table" then
        if isArray(v) then
            out[#out + 1] = "["
            for i, x in ipairs(v) do if i > 1 then out[#out + 1] = "," end; enc(x, out) end
            out[#out + 1] = "]"
        else
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            out[#out + 1] = "{"
            for i, k in ipairs(keys) do
                if i > 1 then out[#out + 1] = "," end
                enc(k, out); out[#out + 1] = ":"
                local x = v[k]
                if x == nil then x = v[tonumber(k)] end
                enc(x, out)
            end
            out[#out + 1] = "}"
        end
    else
        error("json: cannot encode a " .. t)
    end
end

function J.encode(v)
    local out = {}
    enc(v, out)
    return table.concat(out)
end

function J.decode(s)
    local i = 1
    local function ws() i = s:find("[^ \t\r\n]", i) or #s + 1 end
    local value
    local function str()
        local out = {}
        i = i + 1
        while true do
            local c = s:sub(i, i)
            if c == "" then error("json: unterminated string") end
            if c == '"' then i = i + 1; break end
            if c == "\\" then
                local e = s:sub(i + 1, i + 1)
                local map = { b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/" }
                if e == "u" then
                    out[#out + 1] = utf8.char(tonumber(s:sub(i + 2, i + 5), 16)); i = i + 6
                else
                    out[#out + 1] = map[e] or e; i = i + 2
                end
            else
                out[#out + 1] = c; i = i + 1
            end
        end
        return table.concat(out)
    end
    function value()
        ws()
        local c = s:sub(i, i)
        if c == "{" then
            local o = {}
            i = i + 1; ws()
            if s:sub(i, i) == "}" then i = i + 1; return o end
            while true do
                ws(); local k = str(); ws()
                assert(s:sub(i, i) == ":", "json: expected ':'"); i = i + 1
                o[k] = value(); ws()
                local d = s:sub(i, i); i = i + 1
                if d == "}" then return o end
                assert(d == ",", "json: expected ','")
            end
        elseif c == "[" then
            local a = {}
            i = i + 1; ws()
            if s:sub(i, i) == "]" then i = i + 1; return a end
            while true do
                a[#a + 1] = value(); ws()
                local d = s:sub(i, i); i = i + 1
                if d == "]" then return a end
                assert(d == ",", "json: expected ','")
            end
        elseif c == '"' then return str()
        elseif s:sub(i, i + 3) == "true" then i = i + 4; return true
        elseif s:sub(i, i + 4) == "false" then i = i + 5; return false
        elseif s:sub(i, i + 3) == "null" then i = i + 4; return nil
        else
            local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
            assert(num and #num > 0, "json: unexpected '" .. c .. "'")
            i = i + #num
            return math.tointeger(tonumber(num)) or tonumber(num)
        end
    end
    local v = value()
    ws()
    assert(i > #s, "json: trailing text")
    return v
end

return J
