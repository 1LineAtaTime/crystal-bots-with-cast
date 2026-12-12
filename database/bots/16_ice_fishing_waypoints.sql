-- 16_ice_fishing_waypoints.sql
-- Ice Fishing Svargrond (bot_hunt_scripts.id = 28): mark the 25 patrol stands that face a
-- fragile-ice tile so the bot picks the hole open and fishes it.
--
-- WHY THIS FILE EXISTS: the upstream CloudBot script (ice_fishing/waypoints.in) carries 25
-- `action fish_south` lines, one after each of these stands. The importer's action handler had no
-- case for them, so they fell off the end of its elif chain and were dropped silently -- the hunt
-- imported as a plain walking lap past 25 ice holes. The importer (development repository)
-- now maps them to this marker, so a re-import reproduces these rows.
--
-- `fish:0,1` = work the tile at (x, y+1). Verified 25/25 against the live map with
--   (an OTBM id scan of data-otservbr-global/world/otservbr.otbm, area 32160,31140-32220,31240 z7, ids 7200,7236,7237)
-- every one of these stands has fragile ice (7200) at exactly y+1, and every ice tile in the
-- field is claimed by exactly one stand.
--
-- Idempotent and reversible:
--   UPDATE bot_hunt_waypoints SET extra_data = NULL
--    WHERE script_id = 28 AND phase = 'hunt_patrol' AND extra_data = 'fish:0,1';

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32193 AND `pos_y` = 31160 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32193 AND `pos_y` = 31169 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32203 AND `pos_y` = 31175 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32196 AND `pos_y` = 31180 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32206 AND `pos_y` = 31186 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32202 AND `pos_y` = 31194 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32192 AND `pos_y` = 31197 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32203 AND `pos_y` = 31199 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32204 AND `pos_y` = 31206 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32190 AND `pos_y` = 31213 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32201 AND `pos_y` = 31212 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32197 AND `pos_y` = 31217 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32188 AND `pos_y` = 31186 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32178 AND `pos_y` = 31178 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32184 AND `pos_y` = 31168 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32179 AND `pos_y` = 31157 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32178 AND `pos_y` = 31189 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32188 AND `pos_y` = 31192 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32173 AND `pos_y` = 31195 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32173 AND `pos_y` = 31201 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32176 AND `pos_y` = 31210 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32177 AND `pos_y` = 31219 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32184 AND `pos_y` = 31228 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32187 AND `pos_y` = 31225 AND `pos_z` = 7;

UPDATE `bot_hunt_waypoints` SET `extra_data` = 'fish:0,1'
 WHERE `script_id` = 28 AND `phase` = 'hunt_patrol' AND `waypoint_type` = 'stand'
   AND `pos_x` = 32192 AND `pos_y` = 31221 AND `pos_z` = 7;
