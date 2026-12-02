-- ZenithXI 2FA Mog Satchel grant (modules/zenith-public/git-patches/126-NoOtpSatchelGrant.patch and
-- modules/zenith-public/lua/3-complete/otp_satchel_guard.lua).
--
-- LSB's login server sets satchel = inventory for every character on the account after each 2FA
-- login. Patch 126 removes that UPDATE. xi_test cannot log in through the login server, so these
-- cases read the built xi_connect binary next to xi_test (CI's build artifact ships it there) for
-- satchel-setting SQL, and drive the guard that, should the patch ever fail, puts every satchel
-- back to its earned size at login and zone-in and warns staff. The earned size is the char var
-- [Satchel]Size = size + 1 (Bagotrix's side is checked in tests/lqs_bagotrix.lua).

describe('Zenith OTP Mog Satchel grant', function()
    local scratchPath = './otp_satchel_guard_test.bin'
    local sizeVar     = '[Satchel]Size'
    local savedLoginGrants

    ---@type CClientEntityPair
    local player

    local function writeScratch(content)
        local file = assert(io.open(scratchPath, 'wb'), 'precondition: could not write ' .. scratchPath)
        file:write(content)
        file:close()
    end

    -- Text of every 0x017 chat line (printToPlayer) the server sent since the last clear
    local function chatLines(who)
        local lines = {}
        for _, pkt in ipairs(who.packets:getIncoming()) do
            if pkt.type == 0x017 then
                local chars = {}
                for i = 23, pkt.size - 1 do
                    local byte = pkt.data[i]
                    if byte == nil or byte == 0 then
                        break
                    end

                    table.insert(chars, string.char(byte))
                end

                table.insert(lines, table.concat(chars))
            end
        end

        return lines
    end

    local function hasLine(lines, text)
        for _, line in ipairs(lines) do
            if string.find(line, text, 1, true) then
                return true
            end
        end

        return false
    end

    local function satchelSize()
        return player:getContainerSize(xi.inv.MOGSATCHEL)
    end

    -- Give the character a satchel of this size, the way the login server's UPDATE would leave it
    local function setSatchel(size)
        player:changeContainerSize(xi.inv.MOGSATCHEL, size - satchelSize())
        assert(satchelSize() == size, string.format('precondition: satchel size %d, got %d', size, satchelSize()))
    end

    -- nil clears the record
    local function setRecord(size)
        player:setCharVar(sizeVar, size and size + 1 or 0)
    end

    -- Log the character in, or zone it in, as the map server does
    local function login(zoning)
        xi.player.onGameIn(GetPlayerByID(player:getID()), false, zoning or false)
    end

    before_each(function()
        assert(xi.otpSatchelGuard, 'precondition: otp_satchel_guard.lua is not loaded')

        savedLoginGrants = xi.otpSatchelGuard.loginGrants
        player           = xi.test.world:spawnPlayer({ zone = xi.zone.WEST_RONFAURE })
    end)

    after_each(function()
        os.remove(scratchPath)

        if xi.otpSatchelGuard then
            xi.otpSatchelGuard.loginGrants = savedLoginGrants
        end
    end)

    it('the built login server no longer sets the Mog Satchel on 2FA logins', function()
        local grants = xi.otpSatchelGuard.loginBinaryGrantsSatchel()

        assert(grants ~= nil, 'precondition: no xi_connect binary next to xi_test, build the xi_connect target')
        assert(grants == false, 'xi_connect still holds SQL that sets the satchel ("SET a.satchel = b.inventory"): patch 126 did not apply')
        assert(xi.otpSatchelGuard.loginGrants == false, 'the start-up check did not record a patched login server')
    end)

    it('finds satchel-setting SQL in a login binary, also when upstream rewrites it', function()
        writeScratch('\0\0UPDATE char_storage a JOIN char_storage b ON a.charid = b.charid SET a.satchel = b.inventory WHERE\0')
        assert(xi.otpSatchelGuard.loginBinaryGrantsSatchel(scratchPath) == true, 'the guard missed LSB\'s grant SQL')

        writeScratch('\0\0UPDATE char_storage SET SATCHEL=GREATEST(satchel, inventory) WHERE charid = ?\0')
        assert(xi.otpSatchelGuard.loginBinaryGrantsSatchel(scratchPath) == true, 'the guard missed a rewritten grant SQL')

        -- A patched build still names its git branch in the version info
        writeScratch('\0\0zenithdev-296-otp-satchel-grant\0UPDATE accounts SET accounts.timelastmodify = NULL WHERE accounts.id = ?\0')
        assert(xi.otpSatchelGuard.loginBinaryGrantsSatchel(scratchPath) == false, 'the guard reported a grant in a binary without one')

        os.remove(scratchPath)
        assert(xi.otpSatchelGuard.loginBinaryGrantsSatchel(scratchPath) == nil, 'the guard did not report a missing binary as nil')
    end)

    it('removes a satchel the character never earned at login while the login server still grants it', function()
        xi.otpSatchelGuard.loginGrants = true
        setRecord(nil)
        setSatchel(30)

        login()

        assert(satchelSize() == 0, string.format('the login server\'s satchel grant was kept: size %d', satchelSize()))
        assert(player:getCharVar(sizeVar) == 1, string.format('expected a record of 0 earned slots (1), got %d', player:getCharVar(sizeVar)))
    end)

    it('puts an earned 80 slot satchel back at login while the login server still shrinks it', function()
        xi.otpSatchelGuard.loginGrants = true
        setRecord(80)
        setSatchel(30)

        login()

        assert(satchelSize() == 80, string.format('expected the earned satchel back at 80 slots, size %d', satchelSize()))
    end)

    it('never lets a recorded satchel grow past its earned size while the login server still grants', function()
        xi.otpSatchelGuard.loginGrants = true
        setRecord(30)
        setSatchel(80)

        login()

        assert(satchelSize() == 30, string.format('expected the satchel capped at its earned 30 slots, size %d', satchelSize()))
    end)

    it('also puts the satchel back on zone-in while the login server still grants it', function()
        xi.otpSatchelGuard.loginGrants = true
        setRecord(0)
        setSatchel(30)

        login(true)

        assert(satchelSize() == 0, string.format('a satchel granted while online was kept through zoning: size %d', satchelSize()))
    end)

    it('records the satchel held at login and zone-in while the login server is patched, and leaves it alone', function()
        xi.otpSatchelGuard.loginGrants = false
        setRecord(nil)

        login()
        assert(player:getCharVar(sizeVar) == 1, string.format('expected a record of 0 earned slots (1), got %d', player:getCharVar(sizeVar)))

        setSatchel(35) -- e.g. grown by a Gobbiebag quest
        login(true)

        assert(satchelSize() == 35, string.format('a satchel was changed while the login server is patched: size %d', satchelSize()))
        assert(player:getCharVar(sizeVar) == 36, string.format('expected a record of 35 earned slots (36), got %d', player:getCharVar(sizeVar)))
    end)

    it('leaves satchels and records alone when the login server binary was not found', function()
        xi.otpSatchelGuard.loginGrants = nil
        setRecord(nil)
        setSatchel(30)

        login()

        assert(satchelSize() == 30, string.format('a satchel was changed without a start-up check: size %d', satchelSize()))
        assert(player:getCharVar(sizeVar) == 0, 'a satchel was recorded without a start-up check')
    end)

    it('warns GMs at login while the grant is present, and only then', function()
        local entity = GetPlayerByID(player:getID())
        local text   = 'patch 126 did not apply'

        entity:setGMLevel(1)

        xi.otpSatchelGuard.loginGrants = true
        player.packets:clear()
        login()
        assert(hasLine(chatLines(player), text), 'a GM logging in was not warned about the satchel grant')

        player.packets:clear()
        login(true)
        assert(not hasLine(chatLines(player), text), 'a GM was warned again on zoning')

        entity:setGMLevel(0)
        player.packets:clear()
        login()
        assert(not hasLine(chatLines(player), text), 'a player without GM level was warned')

        xi.otpSatchelGuard.loginGrants = false
        entity:setGMLevel(1)
        player.packets:clear()
        login()
        assert(not hasLine(chatLines(player), text), 'a GM was warned although the login server is patched')
    end)
end)
