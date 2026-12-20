-- E2E tests for the MCM ignore lists bug in FoodDelivery.IsFoodItemRetainlisted.
-- MCM.GetList returns a set of enabled template names (no .enabled field), so checking
-- list.enabled caused all four ignore lists to fail to retain enabled items.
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

---@param a string?
---@param b string?
---@return boolean
local function sameGuid(a, b)
    return a ~= nil and b ~= nil and VCHelpers.Format:Guid(a) == VCHelpers.Format:Guid(b)
end

---@return string
local function mustHost()
    return (assert(Osi.GetHostCharacter(), "no host character"))
end

---@return string?
local function campChest()
    return VCHelpers.Camp:GetChestTemplateUUID()
end

---@return string?
local function supplySack()
    local sack = CheckForCampChestSupplySack()
    return sack and sack.Guid or nil
end

---@return string[]
local function campStorageHolders()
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
    return Osi.TemplateIsInInventory(template, holder) or 0
end

---@param template string
---@return integer
local function countInCampStorage(template)
    local total = 0
    for _, holder in ipairs(campStorageHolders()) do
        total = total + countIn(template, holder)
    end
    return total
end

---@param template string
---@param holder string
---@return fun(object: string, inventoryHolder: string): boolean
local function templateAddedTo(template, holder)
    return function(object, inventoryHolder)
        return sameGuid(inventoryHolder, holder) and sameGuid(Osi.GetTemplate(object), template)
    end
end

---@param template string
---@return fun(): boolean
local function templateInCampStorage(template)
    return function()
        return countInCampStorage(template) > 0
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

--- Skip unless MCM, host, camp chest, and clean ownership of the given templates are ready.
---@param ctx any
---@param templates string[]
local function requirePreconditions(ctx, templates)
    if not MCM then ctx.skip("BG3MCM is not loaded") end
    local host = Osi.GetHostCharacter()
    if not host then ctx.skip("No host character") end
    local chest = campChest()
    if not chest then ctx.skip("No active camp chest") end

    -- Teardown removes spawned template copies, so skip if the save already owns them.
    local holders = { host }
    for _, h in ipairs(campStorageHolders()) do
        table.insert(holders, h)
    end
    for _, template in ipairs(templates) do
        for _, holder in ipairs(holders) do
            if countIn(template, holder) > 0 then
                ctx.skip("The save already has template " .. template .. " in " .. holder)
            end
        end
    end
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

--- Add one item of template to holder and wait for AddedTo; remove it during teardown.
---@param ctx any
---@param template string
---@param holder string
---@return string
local function addItem(ctx, template, holder)
    ctx.sandbox:TrackRestore(function()
        local host = Osi.GetHostCharacter()
        local holders = campStorageHolders()
        if host then table.insert(holders, host) end
        if holder ~= host then table.insert(holders, holder) end
        for _, h in ipairs(holders) do
            local n = countIn(template, h)
            if n > 0 then Osi.TemplateRemoveFrom(template, h, n) end
        end
    end)
    Ext.OnNextTick(function()
        Osi.TemplateAddTo(template, holder, 1, 0)
    end)
    local item = ctx.waitForEvent("AddedTo", {
        timeoutTicks = WAIT.timeoutTicks,
        match = templateAddedTo(template, holder),
    })
    return item
end

--- Create a temporary non-party world container near the host and delete it during teardown.
---@param ctx any
---@return string
local function spawnWorldContainer(ctx)
    local container = assert(
        Osi.CreateAtObject(BACKPACK_TEMPLATE, mustHost(), 0, 0, "", 1),
        "failed to create world container"
    )
    ctx.sandbox:TrackRestore(function()
        if Osi.Exists(container) == 1 then
            Osi.RequestDelete(container)
        end
    end)
    return container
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
-- send_items_moved_automatically defaults to false so addItem setup never races the trigger under test.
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
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE, BACKPACK_TEMPLATE })
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local backpack = addItem(ctx, BACKPACK_TEMPLATE, host)
        addItem(ctx, OWLBEAR_EGG_TEMPLATE, backpack)
        addItem(ctx, APPLE_TEMPLATE, backpack)

        moveParty(ctx, "TeleportedToCamp")
        -- Control apple proves camp arrival processed the nested backpack.
        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countIn(APPLE_TEMPLATE, backpack)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, backpack)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
    end)

    D.test("keeps an Owlbear Egg moved into a nested backpack by OnToInventory", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE, BACKPACK_TEMPLATE })
        pinBaseOptions(ctx, { send_items_moved_automatically = true })
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local backpack = addItem(ctx, BACKPACK_TEMPLATE, host)
        -- Spawning fires the real ToInventory event into the nested container.
        addItem(ctx, OWLBEAR_EGG_TEMPLATE, backpack)
        addItem(ctx, APPLE_TEMPLATE, backpack)

        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countIn(APPLE_TEMPLATE, backpack)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, backpack)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
    end)

    D.test("keeps an Owlbear Egg looted into a nested backpack via OnMovedFromTo", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE, BACKPACK_TEMPLATE })
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local sourceContainer = spawnWorldContainer(ctx)
        local backpack = addItem(ctx, BACKPACK_TEMPLATE, host)
        local egg = addItem(ctx, OWLBEAR_EGG_TEMPLATE, backpack)
        local apple = addItem(ctx, APPLE_TEMPLATE, backpack)

        EHandlers.OnMovedFromTo(egg, sourceContainer, backpack, 0)
        EHandlers.OnMovedFromTo(apple, sourceContainer, backpack, 0)

        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countIn(APPLE_TEMPLATE, backpack)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, backpack)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
    end)

    D.test("keeps a purchased Owlbear Egg when move_bought_food is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE, BACKPACK_TEMPLATE })
        pinBaseOptions(ctx, { move_bought_food = true })
        pinQuestListWithOwlbearEgg(ctx)

        leaveCamp(ctx)
        local host = mustHost()
        local vendorSource = spawnWorldContainer(ctx)
        local egg = addItem(ctx, OWLBEAR_EGG_TEMPLATE, host)
        local apple = addItem(ctx, APPLE_TEMPLATE, host)

        EHandlers.OnMovedFromTo(egg, vendorSource, host, 1)
        EHandlers.OnMovedFromTo(apple, vendorSource, host, 1)

        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countIn(APPLE_TEMPLATE, host)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
    end)

    D.test("keeps an Owlbear Egg picked up via RequestCanPickup and FoodDeliveryTimer", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE })
        pinBaseOptions(ctx)
        pinQuestListWithOwlbearEgg(ctx)
        ctx.sandbox:TrackRestore(function()
            FoodDelivery.UpdateAwaitingItem(nil, nil)
        end)

        leaveCamp(ctx)
        local host = mustHost()
        local egg = addItem(ctx, OWLBEAR_EGG_TEMPLATE, host)
        local apple = addItem(ctx, APPLE_TEMPLATE, host)

        Ext.OnNextTick(function()
            EHandlers.OnRequestCanPickup(host, egg, 1)
        end)
        ctx.waitForEvent("TimerFinished", {
            timeoutTicks = TIMER_WAIT.timeoutTicks,
            match = timerIs("FoodDeliveryTimer"),
        })
        waitTicks(ctx, 5)

        -- Control apple proves the FoodDeliveryTimer delivery path moves non-ignored food.
        Ext.OnNextTick(function()
            EHandlers.OnRequestCanPickup(host, apple, 2)
        end)
        ctx.waitForEvent("TimerFinished", {
            timeoutTicks = TIMER_WAIT.timeoutTicks,
            match = timerIs("FoodDeliveryTimer"),
        })
        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countIn(APPLE_TEMPLATE, host)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
    end)

    D.test("does not count an ignored Owlbear Egg toward minimum_food_to_keep", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { OWLBEAR_EGG_TEMPLATE, APPLE_TEMPLATE })
        pinBaseOptions(ctx, { minimum_food_to_keep = 1 })
        pinQuestListWithOwlbearEgg(ctx)

        local host = mustHost()
        addItem(ctx, OWLBEAR_EGG_TEMPLATE, host)
        addItem(ctx, APPLE_TEMPLATE, host)

        FoodDelivery.SendInventoryFoodToChest(host)
        waitTicks(ctx, 5)

        -- Before the fix, the egg is counted as sendable (total=2, keep=1, send=1), sending either item.
        D.expect(countIn(OWLBEAR_EGG_TEMPLATE, host)).toBe(1)
        D.expect(countIn(APPLE_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(OWLBEAR_EGG_TEMPLATE)).toBe(0)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(0)
    end)

    D.test("keeps a healing food item when ignore_healing is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { GOODBERRY_TEMPLATE, APPLE_TEMPLATE })
        pinBaseOptions(ctx, { move_consumables = true })
        setListOption(ctx, "ignore_healing", {
            enabled = true,
            elements = {
                { name = "UNI_CONS_Goodberry", enabled = true },
            },
        })

        local host = mustHost()
        addItem(ctx, GOODBERRY_TEMPLATE, host)
        addItem(ctx, APPLE_TEMPLATE, host)

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(GOODBERRY_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(GOODBERRY_TEMPLATE)).toBe(0)
    end)

    D.test("keeps a weapon food item when ignore_weapons is enabled", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { SALAMI_TEMPLATE, APPLE_TEMPLATE })
        pinBaseOptions(ctx)
        setListOption(ctx, "ignore_weapons", {
            enabled = true,
            elements = {
                { name = "WPN_HUM_Salami_A", enabled = true },
            },
        })

        local host = mustHost()
        addItem(ctx, SALAMI_TEMPLATE, host)
        addItem(ctx, APPLE_TEMPLATE, host)

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateInCampStorage(APPLE_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(1)
        D.expect(countIn(SALAMI_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(SALAMI_TEMPLATE)).toBe(0)
    end)

    D.test("keeps a user-defined food item saved via MCM_Setting_Saved", function(ctx)
        ctx.requireServer()
        requirePreconditions(ctx, { APPLE_TEMPLATE, SALAMI_TEMPLATE })
        pinBaseOptions(ctx)
        setListOption(ctx, "ignore_weapons", {
            enabled = false,
            elements = {
                { name = "WPN_HUM_Salami_A", enabled = true },
            },
        })

        local host = mustHost()
        local apple = addItem(ctx, APPLE_TEMPLATE, host)
        addItem(ctx, SALAMI_TEMPLATE, host)
        local appleTemplateName = assert(VCHelpers.Format:GetTemplateName(apple), "missing apple template name")
        setListOption(ctx, "ignore_user_defined", {
            enabled = true,
            elements = {
                { name = appleTemplateName, enabled = true },
            },
        })

        FoodDelivery.SendInventoryFoodToChest(host)
        ctx.waitUntil(templateInCampStorage(SALAMI_TEMPLATE), WAIT)
        waitTicks(ctx, 5)

        D.expect(countInCampStorage(SALAMI_TEMPLATE)).toBe(1)
        D.expect(countIn(APPLE_TEMPLATE, host)).toBe(1)
        D.expect(countInCampStorage(APPLE_TEMPLATE)).toBe(0)
    end)
end)
