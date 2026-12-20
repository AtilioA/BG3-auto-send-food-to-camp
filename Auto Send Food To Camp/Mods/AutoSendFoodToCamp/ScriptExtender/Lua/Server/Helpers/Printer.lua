local DEBUG_LEVEL_SETTING = "debug_level"

ASFTCPrinter = VolitionCabinetPrinter:New({
    Prefix = "Auto Send Food To Camp",
    ApplyColor = true,
    DebugLevel = MCM.Get(DEBUG_LEVEL_SETTING),
})

-- Update the Printer debug level when the setting is changed, since the value is only used during the object's creation
Ext.ModEvents["BG3MCM"]["MCM_Setting_Saved"]:Subscribe(function(payload)
    if not payload or payload.modUUID ~= ModuleUUID or not payload.settingId then return end

    if payload.settingId == DEBUG_LEVEL_SETTING then
        ASFTCPrint(0, "Setting debug level to %s", payload.value)
        ASFTCPrinter.DebugLevel = MCM.Get(DEBUG_LEVEL_SETTING)
    end
end)

--- Print an informational message when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCPrint(debugLevel, ...)
    ASFTCPrinter:SetFontColor(0, 255, 255)
    ASFTCPrinter:Print(debugLevel, ...)
end

--- Print a test message when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCTest(debugLevel, ...)
    ASFTCPrinter:SetFontColor(100, 200, 150)
    ASFTCPrinter:PrintTest(debugLevel, ...)
end

--- Print a debug message when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCDebug(debugLevel, ...)
    ASFTCPrinter:SetFontColor(200, 200, 0)
    ASFTCPrinter:PrintDebug(debugLevel, ...)
end

--- Print a warning message when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCWarn(debugLevel, ...)
    ASFTCPrinter:SetFontColor(255, 100, 50)
    ASFTCPrinter:PrintWarning(debugLevel, ...)
end

--- Dump a value when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCDump(debugLevel, ...)
    ASFTCPrinter:SetFontColor(190, 150, 225)
    ASFTCPrinter:Dump(debugLevel, ...)
end

--- Dump an array when debugLevel is enabled.
---@param debugLevel integer
---@param ... any
function ASFTCDumpArray(debugLevel, ...)
    ASFTCPrinter:DumpArray(debugLevel, ...)
end
