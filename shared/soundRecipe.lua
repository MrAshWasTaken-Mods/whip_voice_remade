--[[
    Original codebase from whip_voice (https://github.com/WHIPFX/whip_voice)
    Licensed under GNU LGPL 3.0 (see COPYING.LESSER and NOTICE.md)
    Modified 2026 for whip_voice_remade (Qbox / ox_lib modular OO rewrite)
]]

local soundBlocks = require 'shared.soundBlocks'

local blocks = soundBlocks.blocks
local limits = soundBlocks.limits

---@class SoundRecipeValidator
local soundRecipe = {}

local sortedSourceNames = (function()
    local list = {}
    for blockName in pairs(limits.sourceBlocks) do
        list[#list + 1] = blockName
    end
    table.sort(list)
    return table.concat(list, ', ')
end)()

---@param value unknown
---@return boolean
function soundRecipe.isFuncRef(value)
    return type(value) == 'table' and rawget(value, '__cfx_functionReference') ~= nil
end

---@param value unknown
---@return boolean
function soundRecipe.isCallable(value)
    return type(value) == 'function' or soundRecipe.isFuncRef(value)
end

---@param value unknown
---@return boolean
local function isFiniteNumber(value)
    return type(value) == 'number' and value == value and value ~= math.huge and value ~= -math.huge
end

---Validate and normalize a DSP recipe table using rawget (safe against cfx function refs).
---@param recipe unknown
---@return SoundRecipe? normalized
---@return string? errorReason
function soundRecipe.validate(recipe)
    if type(recipe) ~= 'table' or soundRecipe.isFuncRef(recipe) then
        return nil, 'a recipe is a list of blocks'
    end

    local blockCount = #recipe
    if blockCount > limits.blocks then
        return nil, ('at most %d blocks'):format(limits.blocks)
    end

    local out = table.create(blockCount, 0)
    local sources = 0

    for i = 1, blockCount do
        local rawBlock = rawget(recipe, i)
        if type(rawBlock) ~= 'table' or soundRecipe.isFuncRef(rawBlock) then
            return nil, ('block %d is not a table'):format(i)
        end

        local name = rawget(rawBlock, 'type')
        if name == nil then
            name = rawget(rawBlock, 1)
        end

        local spec = type(name) == 'string' and rawget(blocks, name) or nil
        if not spec then
            return nil, ('block %d: there is no block called %s'):format(i, tostring(name))
        end

        if limits.sourceBlocks[name] then
            sources += 1
            if sources > limits.sources then
                return nil, ('at most %d blocks that make sound of their own (%s)'):format(limits.sources, sortedSourceNames)
            end
        end

        local block = { type = name }

        for key, paramSpec in pairs(spec) do
            local rawValue = rawget(rawBlock, key)
            if type(paramSpec[1]) == 'number' then
                if rawValue == nil then
                    block[key] = paramSpec[3]
                else
                    local num = tonumber(rawValue)
                    if not isFiniteNumber(num) then
                        return nil, ('block %d (%s): %s is a number'):format(i, name, key)
                    end
                    ---@cast num number
                    block[key] = math.max(paramSpec[1], math.min(paramSpec[2], num))
                end
            else
                if rawValue == nil then
                    block[key] = paramSpec[1]
                else
                    if not lib.table.contains(paramSpec, rawValue) then
                        return nil, ('block %d (%s): %s is one of %s'):format(i, name, key, table.concat(paramSpec, ', '))
                    end
                    block[key] = rawValue
                end
            end
        end

        out[#out + 1] = block
    end

    return out
end

return soundRecipe

