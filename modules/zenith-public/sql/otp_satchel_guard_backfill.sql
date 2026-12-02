-- Records every character's current Mog Satchel size as the size they earned, once.
--
-- Read by modules/zenith-public/lua/3-complete/otp_satchel_guard.lua (ZENITHDEV-296): if git
-- patch 126 ever stops applying and the login server grants satchels again, a satchel is put
-- back to this size at login. The value is size + 1, so 0 means "no record".
--
-- dbtool imports module SQL on every update, so this only runs while the marker
-- [Satchel]SizeBackfill is missing. A later run can then never record a satchel that a broken
-- login server gave out. After the first run the module keeps the records in step at login.

INSERT IGNORE INTO `char_vars` (`charid`, `varname`, `value`)
SELECT `charid`, '[Satchel]Size', `satchel` + 1
FROM `char_storage`
WHERE NOT EXISTS (SELECT 1 FROM `server_variables` WHERE `name` = '[Satchel]SizeBackfill');

INSERT IGNORE INTO `server_variables` (`name`, `value`) VALUES ('[Satchel]SizeBackfill', 1);
