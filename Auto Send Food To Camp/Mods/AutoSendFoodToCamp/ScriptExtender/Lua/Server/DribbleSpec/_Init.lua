if Mods.Dribbles then
    D = Mods.Dribbles.RegisterTestGlobals({
        commandAlias = "asftc_d",
        ownerModuleUUID = ModuleUUID,
    })

    Ext.Require("Server/DribbleSpec/IgnoreLists.test.lua")
end
