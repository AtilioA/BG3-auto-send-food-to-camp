-- E2E tests for the MCM ignore lists bug in FoodDelivery.IsFoodItemRetainlisted.
-- MCM.List.GetEnabled returns a set of enabled template names with no .enabled field, so checking list.enabled caused all four ignore lists to miss enabled items.
-- Every test below is designed to fail before removing the redundant .enabled checks and pass after.

local OWLBEAR_EGG_TEMPLATE = "374111f7-6756-4f5f-b6e3-e45e8d25def0"
local GOODBERRY_TEMPLATE = "de6b186e-839e-41d0-87af-a1a9d9327785"
local SALAMI_TEMPLATE = "e082f373-81ec-4f4b-818b-9ee86952e2fa"
local APPLE_TEMPLATE = "e8bbe73a-e1dc-4d2e-910f-318db7aee382"
local BACKPACK_TEMPLATE = "f81999db-1f55-4251-8084-526cf74530e6"

local WAIT = { timeoutTicks = 60 }
-- FoodDeliveryTimer is a 500 ms Osiris timer; allow extra headroom for low frame rates.
local TIMER_WAIT = { timeoutTicks = 300 }
-- Camp moves can load another level, so they get a wider bound.
local CAMP_WAIT = { timeoutTicks = 1800 }
-- Set by GLO_Camp on TeleportedToCamp and cleared on TeleportedFromCamp.
local IN_CAMP_TAG = "7fe47378-d9dc-48b4-b7be-53efbfbdca20"

local LIST_TO_RETAIN_KEY = {
    ignore_quests = "quests",
    ignore_healing = "healing",
    ignore_weapons = "weapons",
    ignore_user_defined = "user_defined",
}

---@class TrackedSpawn
---@field guid string
---@field template string
---@field beforeStorage integer

---@param a GUIDSTRING?
---@param b GUIDSTRING?
---@return boolean
local function sameGuid(a, b)
    return a ~= nil and b ~= nil and VCHelpers.Format:Guid(a) == VCHelpers.Format:Guid(b)
end

---@return string
local function mustHost()
    local host = Osi.GetHostCharacter()
    if not host then error("no host character") end
    return tostring(host)
end

---@return string?
local function campChest()
    return VCHelpers.Camp:GetChestTemplateUUID()
end

---@return string?
local function supplySack()
    local sack = CheckForCampChestSupplySack()
    if sack then return sack.Guid end
    return nil
end

---@return string[]
local function campStorageHolders()
    ---@type string[]
    local holders = {}
    local chest = campChest()
    if chest then table.insert(holders, chest) end
    local sack = supplySack()
    if sack then table.insert(holders, sack) end
    return holders
end

---@param template string
---@param holder string
---@return integer
local function countIn(template, holder)
    local count = Osi.TemplateIsInInventory(template, holder)
    return math.tointeger(count) or 0
end

---@param template string
---@return integer
local function countInCampStorage(template)
    local total = 0
    for _, holder in ipairs(campStorageHolders()) do
        ---@type integer
        local nextTotal = total + countIn(template, holder)
        total = nextTotal
    end
    return total
end

---@param guid string
---@param holder string
---@return boolean
local function isInHolder(guid, holder)
    if Osi.Exists(guid) ~= 1 then return false end
    local itemEntity = VCHelpers.Object:GetEntity(guid)
    local holderEntity = VCHelpers.Object:GetEntity(holder)
    if itemEntity and holderEntity then
        return itemEntity == holderEntity or VCHelpers.Inventory:ItemIsInInventory(itemEntity, holderEntity)
    end
    return false
end

---@param template string
---@param holder string
---@return fun(object: string, inventoryHolder: string): boolean
local function templateAddedTo(template, holder)
    return function(object, inventoryHolder)
        local itemTemplate = Osi.GetTemplate(object)
        if not itemTemplate then return false end
        return sameGuid(inventoryHolder, holder) and sameGuid(tostring(itemTemplate), template)
    end
end

---@param entry TrackedSpawn
---@return fun(): boolean
local function templateStorageIncreased(entry)
    return function()
        return countInCampStorage(entry.template) >= entry.beforeStorage + 1
    end
end

---@param target string
---@return fun(character: string): boolean
local function characterIs(target)
    return function(character)
        return sameGuid(character, target)
    end
end

---@param expected string
---@return fun(timerName: string): boolean
local function timerIs(expected)
    return function(timerName)
        return timerName == expected
    end
end

---@param character string
---@return boolean
local function inCamp(character)
    return Osi.IsTagged(character, IN_CAMP_TAG) == 1
end

--- Skip unless MCM, host, and active camp chest are ready.
---@param ctx any
local function requirePreconditions(ctx)
    if not MCM then ctx.skip("BG3MCM is not loaded") end
    if not Osi.GetHostCharacter() then ctx.skip("No host character") end
    if not campChest() then ctx.skip("No active camp chest") end
end

--- Set MCM scalar options and restore the old values after the test.
---@param ctx any
---@param values table<string, any>
local function setOptions(ctx, values)
    for id, value in pairs(values) do
        local old = MCM.Get(id)
        ctx.sandbox:TrackRestore(function()
            MCM.Set(id, old)
        end)
        MCM.Set(id, value)
    end
end

--- Set an MCM list_v2 option with shouldEmitEvent = true so MCM_Setting_Saved refreshes FoodDelivery.retainlist.
---@param ctx any
---@param settingId string
---@param value table
local function setListOption(ctx, settingId, value)
    local retainKey = assert(LIST_TO_RETAIN_KEY[settingId], "unknown list setting: " .. settingId)
    local oldValue = VCHelpers.Format:DeepCopy(MCM.Get(settingId))
    local oldRetain = FoodDelivery.retainlist[retainKey]
    ctx.sandbox:TrackRestore(function()
        MCM.Set(settingId, oldValue, ModuleUUID, true)
        FoodDelivery.retainlist[retainKey] = oldRetain
    end)
    MCM.Set(settingId, value, ModuleUUID, true)
end

--- Pin the default Owlbear Egg quest ignore list.
---@param ctx any
local function pinQuestListWithOwlbearEgg(ctx)
    setListOption(ctx, "ignore_quests", {
        enabled = true,
        elements = {
            { name = "Quest_CON_OwlBearEgg", enabled = true },
            { name = "S_FOR_OwlBear_Egg", enabled = true },
        },
    })
end

--- Spawn one item of template into holder, capture its exact GUID, and delete only that copy during teardown.
---@param ctx any
---@param template string
---@param holder string
---@return TrackedSpawn
local function trackSpawn(ctx, template, holder)
    local beforeStorage = countInCampStorage(template)
    ---@type string|nil
    local spawnedGuid = nil
    ctx.sandbox:TrackRestore(function()
        if not spawnedGuid then return end
        if Osi.Exists(spawnedGuid) == 1 then
            Osi.RequestDelete(spawnedGuid)
            return
        end
        -- Merged into an existing stack in camp storage during delivery; remove at most 1 extra copy.
        if countInCampStorage(template) <= beforeStorage then return end
        for _, storageHolder in ipairs(campStorageHolders()) do
            if countIn(template, storageHolder) > 0 then
                Osi.TemplateRemoveFrom(template, storageHolder, 1)
                return
            end
        end
    end)
    Ext.OnNextTick(function()
        Osi.TemplateAddTo(template, holder, 1, 0)
    end)
    ---@type string
    local item = ctx.waitForEvent("AddedTo", {
        timeoutTicks = WAIT.timeoutTicks,
        match = templateAddedTo(template, holder),
    })
    spawnedGuid = item
    return {
        guid = item,
        template = template,
        beforeStorage = beforeStorage,
    }
end

--- Create a temporary non-party world container near the host and delete it during teardown.
---@param ctx any
---@return string
local function spawnWorldContainer(ctx)
    local container = Osi.CreateAtObject(BACKPACK_TEMPLATE, mustHost(), 0, 0, "", 1)
    if not container then error("failed to create world container") end
    local containerGuid = tostring(container)
    ctx.sandbox:TrackRestore(function()
        if Osi.Exists(containerGuid) == 1 then Osi.RequestDelete(containerGuid) end
    end)
    return containerGuid
end

--- Advance a small number of ticks so any scheduled OnTicks delivery has time to run.
---@param ctx any
---@param ticks integer
local function waitTicks(ctx, ticks)
    for _ = 1, ticks do
        ctx.nextTick()
    end
end

--- Press the camp button for the host's party.
local function toggleCamp()
    Osi.PROC_TeleportToFromCamp(mustHost())
end

--- Toggle camp and wait until the host raises the given camp event.
---@param ctx any
---@param event "TeleportedToCamp"|"TeleportedFromCamp"
local function moveParty(ctx, event)
    Ext.OnNextTick(toggleCamp)
    ctx.waitForEvent(event, { timeoutTicks = CAMP_WAIT.timeoutTicks, match = characterIs(mustHost()) })
end

--- Take the party out of camp so the test can enter it again; restore afterwards.
---@param ctx any
local function leaveCamp(ctx)
    local host = mustHost()
    local startedInCamp = inCamp(host)
    ctx.sandbox:TrackRestore(function()
        if inCamp(mustHost()) == startedInCamp then return end
        if startedInCamp then
            moveParty(ctx, "TeleportedToCamp")
        else
            moveParty(ctx, "TeleportedFromCamp")
        end
    end)
    if startedInCamp then moveParty(ctx, "TeleportedFromCamp") end
end

--- Pin all settings read by FoodDelivery and EventHandlers.
-- send_items_moved_automatically defaults to false so trackSpawn setup never races the trigger under test.
---@param ctx any
---@param extra table<string, any>?
local function pinBaseOptions(ctx, extra)
    local options = {
        mod_enabled = true,
        send_existing_food = true,
        nested_containers = true,
        send_items_moved_automatically = false,
        move_bought_food = false,
        move_food = true,
        move_alcohol = true,
        move_consumables = false,
        minimum_food_to_keep = 0,
        maximum_rarity = "Common",
        send_to_supply_sack = true,
        ticks_to_wait_before_delivery = 1,
    }
    for id, value in pairs(extra or {}) do
        options[id] = value
    end
    setOptions(ctx, options)
end

D.describe("ASFTC ignore lists", { tags = { "e2e", "server", "destructive" } }, function()
    D.test("keeps an Owlbear Egg in a nested backpack on camp arrival", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        moveParty(ctx, "TeleportedToCamp")
        -- Control apple proves camp arrival processed the nested backpack.
        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, backpack.guid)).toBe(true)
    end)

    D.test("keeps an Owlbear Egg moved into a nested backpack by OnToInventory", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx, { send_items_moved_automatically = true })
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local sourceContainer = spawnWorldContainer(ctx)
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, sourceContainer)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, sourceContainer)

        -- TemplateAddTo does not fire the ToInventory hook; call Osi.ToInventory directly.
        Ext.OnNextTick(function()
            Osi.ToInventory(egg.guid, backpack.guid, 1, 0, 0)
            Osi.ToInventory(apple.guid, backpack.guid, 1, 0, 0)
        end)

        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(egg.template)).toBe(egg.beforeStorage)
    end)

    D.test("keeps an Owlbear Egg looted into a nested backpack via OnMovedFromTo", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local sourceContainer = spawnWorldContainer(ctx)
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        EHandlers.OnMovedFromTo(egg.guid, sourceContainer, backpack.guid, 0)
        EHandlers.OnMovedFromTo(apple.guid, sourceContainer, backpack.guid, 0)

        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(egg.template)).toBe(egg.beforeStorage)
    end)

    D.test("keeps a purchased Owlbear Egg when move_bought_food is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx, { move_bought_food = true })
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local vendorSource = spawnWorldContainer(ctx)
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        EHandlers.OnMovedFromTo(egg.guid, vendorSource, host, 1)
        EHandlers.OnMovedFromTo(apple.guid, vendorSource, host, 1)

        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(egg.template)).toBe(egg.beforeStorage)
    end)

    D.test("keeps an Owlbear Egg picked up via RequestCanPickup and FoodDeliveryTimer", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)
        ctx.sandbox:TrackRestore(function()
            FoodDelivery.UpdateAwaitingItem(nil, nil)
        end)

        leaveCamp(ctx)
        local host = mustHost()
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        Ext.OnNextTick(function()
            EHandlers.OnRequestCanPickup(host, egg.guid, 1)
        end)
        ctx.waitForEvent("TimerFinished", {
            timeoutTicks = TIMER_WAIT.timeoutTicks,
            match = timerIs("FoodDeliveryTimer"),
        })
        waitTicks(ctx, 5)

        -- Control apple proves the FoodDeliveryTimer delivery path moves non-ignored food.
        Ext.OnNextTick(function()
            EHandlers.OnRequestCanPickup(host, apple.guid, 2)
        end)
        ctx.waitForEvent("TimerFinished", {
            timeoutTicks = TIMER_WAIT.timeoutTicks,
            match = timerIs("FoodDeliveryTimer"),
        })
        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(egg.template)).toBe(egg.beforeStorage)
    end)

    D.test("does not count an ignored Owlbear Egg toward minimum_food_to_keep", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        local host = mustHost()
        if VCHelpers.Food:GetFoodInInventory(host, false) ~= nil then
            ctx.skip(
                "Host inventory already contains food; minimum_food_to_keep test requires no pre-existing food on host"
            )
        end
        pinBaseOptions(ctx, { minimum_food_to_keep = 1 })
        pinQuestListWithOwlbearEgg(ctx)

        local egg = trackSpawn(ctx, OWLBEAR_EGG_TEMPLATE, host)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, host)

        FoodDelivery.SendInventoryFoodToChest(host)
        waitTicks(ctx, 5)

        -- Before the fix, the egg is counted as sendable (total=2, keep=1, send=1), sending either item.
        D.expect(Osi.Exists(egg.guid)).toBe(1)
        D.expect(Osi.Exists(apple.guid)).toBe(1)
        D.expect(isInHolder(egg.guid, host)).toBe(true)
        D.expect(isInHolder(apple.guid, host)).toBe(true)
        D.expect(countInCampStorage(egg.template)).toBe(egg.beforeStorage)
        D.expect(countInCampStorage(apple.template)).toBe(apple.beforeStorage)
    end)

    D.test("keeps a healing food item when ignore_healing is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx, { move_consumables = true })
        setListOption(ctx, "ignore_healing", {
            enabled = true,
            elements = {
                { name = "UNI_CONS_Goodberry", enabled = true },
            },
        })

        local host = mustHost()
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local goodberry = trackSpawn(ctx, GOODBERRY_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(goodberry.guid)).toBe(1)
        D.expect(isInHolder(goodberry.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(goodberry.template)).toBe(goodberry.beforeStorage)
    end)

    D.test("keeps a weapon food item when ignore_weapons is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx)
        setListOption(ctx, "ignore_weapons", {
            enabled = true,
            elements = {
                { name = "WPN_HUM_Salami_A", enabled = true },
            },
        })

        local host = mustHost()
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local salami = trackSpawn(ctx, SALAMI_TEMPLATE, backpack.guid)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateStorageIncreased(apple), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(apple.template) >= apple.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(salami.guid)).toBe(1)
        D.expect(isInHolder(salami.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(salami.template)).toBe(salami.beforeStorage)
    end)

    D.test("keeps a user-defined food item saved via MCM_Setting_Saved", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx)
        pinBaseOptions(ctx)
        setListOption(ctx, "ignore_weapons", {
            enabled = false,
            elements = {
                { name = "WPN_HUM_Salami_A", enabled = true },
            },
        })

        local host = mustHost()
        local backpack = trackSpawn(ctx, BACKPACK_TEMPLATE, host)
        local apple = trackSpawn(ctx, APPLE_TEMPLATE, backpack.guid)
        local salami = trackSpawn(ctx, SALAMI_TEMPLATE, backpack.guid)
        local appleTemplateName = assert(VCHelpers.Format:GetTemplateName(apple.guid), "missing apple template name")
        setListOption(ctx, "ignore_user_defined", {
            enabled = true,
            elements = {
                { name = appleTemplateName, enabled = true },
            },
        })

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateStorageIncreased(salami), WAIT)
        waitTicks(ctx, 5)

        D.expect(isInHolder(salami.guid, backpack.guid)).toBe(false)
        D.expect(countInCampStorage(salami.template) >= salami.beforeStorage + 1).toBe(true)
        D.expect(Osi.Exists(apple.guid)).toBe(1)
        D.expect(isInHolder(apple.guid, backpack.guid)).toBe(true)
        D.expect(countInCampStorage(apple.template)).toBe(apple.beforeStorage)
    end)
end)
