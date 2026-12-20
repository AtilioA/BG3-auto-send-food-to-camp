local mod = Ext.Mod.GetMod(ModuleUUID)
if mod then setmetatable(Mods[mod.Info.Directory], { __index = Mods.VolitionCabinet }) end

local deps = {
    VCModuleUUID = "f97b43be-7398-4ea5-8fe2-be7eb3d4b5ca",
    MCMModuleUUID = "755a8a72-407f-4f0d-9a33-274ac0f0b53d",
}
if not Ext.Mod.IsModLoaded(deps.VCModuleUUID) then
    Ext.Utils.Print(
        "Volition Cabinet is missing and is a hard requirement. PLEASE MAKE SURE IT IS ENABLED IN YOUR MOD MANAGER."
    )
end

if not Ext.Mod.IsModLoaded(deps.MCMModuleUUID) then
    Ext.Utils.Print(
        "BG3 Mod Configuration Menu is missing and is a hard requirement. PLEASE MAKE SURE IT IS ENABLED IN YOUR MOD MANAGER."
    )
end

---Ext.Require files at the path
---@param path string
---@param files string[]
function RequireFiles(path, files)
    for _, file in pairs(files) do
        Ext.Require(string.format("%s%s.lua", path, file))
    end
end

RequireFiles("Server/", {
    "Helpers/_Init",
    "FoodDelivery",
    "EventHandlers",
    "SubscribedEvents",
    "DribbleSpec/_Init",
})

local modVersion = mod and mod.Info.ModVersion
if modVersion == nil then
    ASFTCWarn(0, "Volitio's Auto Send Food To Camp loaded (version unknown)")
else
    -- Remove the last element (build/revision number) from the modVersion table
    table.remove(modVersion)

    local versionNumber = table.concat(modVersion, ".")
    ASFTCPrint(0, "Volitio's Auto Send Food To Camp version %s loaded", versionNumber)
end

SubscribedEvents.SubscribeToEvents()
