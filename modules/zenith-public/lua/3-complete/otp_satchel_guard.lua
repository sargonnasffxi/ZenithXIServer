-----------------------------------
-- OTP Mog Satchel guard
-- Requires git patch: 126-NoOtpSatchelGrant.patch
-- Use in tandem with sql/otp_satchel_guard_backfill.sql
--
-- LSB's login server gives every character on an account a Mog Satchel (sized to the
-- inventory) after each 2FA login. Patch 126 removes that, but apply_patches.py only prints
-- ERROR and carries on when a patch stops applying. So at map server start this module reads
-- the built login server binary for any SQL that sets the satchel:
-- - none: the satchel size each character has at login or zone-in is recorded as earned.
-- - found: logs ERROR lines, warns GMs, and at every login and zone-in puts the satchel back
--   to the recorded size (no record = 0), so a grant is never kept and nothing grows.
-- - no binary found: does nothing.
-- The record is the char var [Satchel]Size = size + 1, also set by Bagotrix on purchase and,
-- for characters that already exist, by the backfill SQL. (ZENITHDEV-296)
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('c_otp_satchel_guard')

local sizeVar = '[Satchel]Size'

-- Kept on reload: the start-up check only runs once, and resetting this would switch the guard off
xi.otpSatchelGuard = xi.otpSatchelGuard or {}

-- true when the binary holds SQL that sets the satchel, false when it does not, nil when no binary was found.
-- Matches any "satchel =" rather than LSB's exact statement, so an upstream rewrite of the grant still counts.
xi.otpSatchelGuard.loginBinaryGrantsSatchel = function(path)
    local paths = path and { path } or { './xi_connect.exe', './xi_connect' }

    for _, binaryPath in ipairs(paths) do
        local file = io.open(binaryPath, 'rb')
        if file then
            local content = file:read('*a')
            file:close()

            return string.find(string.lower(content), 'satchel%s*=') ~= nil
        end
    end

    return nil
end

-- Records the satchel the character has now as earned (Bagotrix calls this after a sale)
xi.otpSatchelGuard.recordSize = function(player)
    player:setCharVar(sizeVar, player:getContainerSize(xi.inv.MOGSATCHEL) + 1)
end

-- Earned satchel size, or nil when the character has no record
xi.otpSatchelGuard.recordedSize = function(player)
    local value = player:getCharVar(sizeVar)
    if value == 0 then
        return nil
    end

    return value - 1
end

-- Run at login and zone-in: record the size while the login server is patched, restore it while it is not
xi.otpSatchelGuard.enforce = function(player)
    local grants = xi.otpSatchelGuard.loginGrants

    -- No start-up check: nothing to go on
    if grants == nil then
        return
    end

    local size     = player:getContainerSize(xi.inv.MOGSATCHEL)
    local recorded = xi.otpSatchelGuard.recordedSize(player)

    if not grants then
        if recorded ~= size then
            xi.otpSatchelGuard.recordSize(player)
        end

        return
    end

    local earned = recorded or 0
    if recorded == nil then
        player:setCharVar(sizeVar, 1)
    end

    if size == earned then
        return
    end

    player:changeContainerSize(xi.inv.MOGSATCHEL, earned - size)

    -- A container cannot shrink below the items in it
    if player:getContainerSize(xi.inv.MOGSATCHEL) ~= earned then
        print(string.format('[otpSatchelGuard] ERROR: could not put %s\'s Mog Satchel back to %d slots (it holds items).', player:getName(), earned))
    else
        print(string.format('[otpSatchelGuard] Put %s\'s Mog Satchel back from %d to %d slots.', player:getName(), size, earned))
    end
end

m:addOverride('xi.server.onServerStart', function()
    super()

    local grants = xi.otpSatchelGuard.loginBinaryGrantsSatchel()
    xi.otpSatchelGuard.loginGrants = grants

    if grants == nil then
        print('[otpSatchelGuard] xi_connect binary not found next to the map server, satchel grant check not run.')
    elseif grants then
        print('[otpSatchelGuard] ERROR: xi_connect still sets the Mog Satchel on 2FA logins.')
        print('[otpSatchelGuard] ERROR: git patch 126-NoOtpSatchelGrant.patch did not apply. Fix it, rebuild xi_connect and restart it.')
        print('[otpSatchelGuard] Until then, every satchel is put back to its earned size at login and zone-in.')
    end
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    super(player, firstLogin, zoning)

    -- Also on zone-in: the login server can grant while the character is online, and zoning reloads it from the database
    xi.otpSatchelGuard.enforce(player)

    if
        xi.otpSatchelGuard.loginGrants and
        not zoning and
        player:getGMLevel() > 0
    then
        player:printToPlayer('[Staff] The login server still grants the Mog Satchel on 2FA logins: patch 126 did not apply.', xi.msg.channel.SYSTEM_3)
    end
end)
