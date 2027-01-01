# Changelog

All notable changes of **Field Health: Crop Diseases & Pests** are listed here, the newest first.

## Version numbers

Versions have four numbers, **A.B.C.D**:

| Number | Name | Raised when |
|---|---|---|
| **A** | Generation | the whole mod changes in a big way: a new simulation, a rework of how the mod is played, a port to a new game |
| **B** | Features | there is something new for players: threats, crops, products, settings, map or HUD features, a language, support for a DLC or another mod |
| **C** | Fixes | bugs are fixed or numbers are balanced: texts and help, compatibility with maps and mods, performance, models and textures |
| **D** | Hotfix | an urgent problem right after a release is fixed (an error, a missing file) and nothing else changes |

Raising a number sets the numbers after it to 0: 1.2.3.4 → 1.3.0.0. When a version brings several kinds of changes, the highest one counts.
**Every version loads the savegames of all earlier versions**, so nothing you own or set in the game is lost by an update.

## [1.8.0.0] - 2027-01-01

### Added

- **Works with MiniMap Plus:** the protection, diseases and pests layers are now pages of its minimap, after its last page and in both directions, and their names stand where MiniMap Plus names its pages. The minimap key and the protection layer that turns on by itself still work, and when they are done the page you had before comes back. Works in multiplayer too. Thanks to farmHoller for the idea and the detailed description (issue #3).
- **Works with Realistic Water & Soil Management** (issue #2, thanks to MX5Marc for the review):
  - The water in the topsoil of a field now counts in the infection pressure, together with the weather of the last days. Wet soil, for example after irrigation, helps threats that like it wet, and dry soil helps those that like it dry. Ordinary soil changes nothing, and the setting *Influence of weather* covers this too.
  - Its soil and roots are new causes of the risk, shown in the *Diseases and pests* box: waterlogged soil (diseases that live in the soil or like it wet), compacted soil (diseases, most of all those living in the soil), drought (threats that like it dry) and weak roots (all threats). Each of them raises the risk by at most 10 to 50%, and the setting *Influence of farming* covers them.
  - Crop destroyed by a threat is now reported to that mod, so its crop state and map layers no longer show crop that is gone.
  - Its weather already worked before: it sets the weather of the game, which Field Health reads every hour.
  - The console command `fhInfo` shows the soil water and the state of the soil of the field.
- **Switches for the cooperation with other mods:** the new settings section *Cooperation with mods* appears only while Precision Farming, Realistic Water & Soil Management or MiniMap Plus is active, with one switch for each of them. The Precision Farming switch moved there from *Chance of threats*. The admin decides about the first two, and every player about MiniMap Plus on their own minimap. All are on by default, and without these mods their parts stay off and change nothing.
- **Two new difficulty levels: *Realistic* and *Brutal*.** The three old levels are now called *Easy (Casual)*, *Normal (Casual)* and *Hard (Casual)* and work as before. The new ones set eleven more options:
  - *Realistic*: farming and weather matter more, a spray protects for two months, clover and alfalfa can get threats, and every field can get them (no farm limit). Good farming pays off, neglect costs more.
  - *Brutal*: the highest chances, fast and large outbreaks, a spray protects for one month, a ripe crop is not safe either, and the field box doesn't show the risk.
  - Going back to a Casual level puts these options back to what they were (after loading a savegame, to the defaults). No setting changes until you pick a level, and prices and spray rates stay yours on every level.
- **Threats start where the problem is.** Until now only threats brought by weeds started in the weeds, all others anywhere on the field. Now the mod looks at the field place by place when a threat starts: fertilizer, lime, ploughing, stubble, rolling and weeds, with Precision Farming nitrogen, pH and soil type, and with Realistic Water & Soil Management wet, compacted and dry soil and weak roots. The worse a place is for that threat, the more likely it starts there, and several problems at one place add up. On a field that is the same everywhere it still starts at random, and sprayed places are still safe.
  - How often threats come did not change: the risk and its cause in the *Diseases and pests* box are still those of the whole field. Crop rotation, kinds of fertilizer and the weather count for the whole field too.
  - `fhInfo here` also shows the state and the risk at the place where you stand, and `fhSet` starts threats in the same places as the game does.

### Fixed

- The *Diseases and pests* box is safer against staying hidden on a sown field: it now also appears when the game reports no field ground under the crop or doesn't ask for field info boxes. `fhInfo` tells what decides about the box.

### Removed

- The *Field overview* layer of the map page and its tip. It repeated what the *Protection*, *Diseases* and *Pests* layers already show.
- The lines about threats and protection in the farmland box of the map (price, soil type). The mod no longer touches that box. The map layers and the *Diseases and pests* box show the same.

## [1.7.0.0] - 2027-01-01

### Added

- **Fields made from scratch:** field ground you make away from the fields of the map, for example with a forest mulcher and a plough, now works like every other field. It can get diseases and pests, has its own protection and alerts and shows on the map. The mod finds such a field by itself after a while, from 0.05 ha up, and gives it the number of its farmland ("45", or "45b" when there are several fields on it). Its season counts from the day it is found, so nothing suddenly appears after the update. The new setting *Fields made by players* switches them off; it is on by default, also in older savegames.
- **Difficulty level** at the top of the settings: *Easy*, *Normal* and *Hard* set eight options at once (calm start, chances, progression, spread, neighbouring fields, crop damage and the coverage for full protection). When you change one of them yourself it says *Custom*. Your settings stay as they are until you pick a level, and *Custom* brings your own mix back until you leave the game.
- **Field overview**, a new layer on the *Crop protection* map page. Every field has one colour (threat, not fully protected, all fine), and below the legend there is a list of your fields, the most urgent ones first. Click a field in the list and the map moves to it.
- **Alert at the end of the protection:** when you shortened the spray protection in the settings, you now get an alert once it runs out on a field that can still get a threat this season. It names the product to spray.
- **Size of the field box** for every player: full as before, short (only threats and protection) or off.
- **Automatic minimap layer** for every player: you can switch off the protection layer that turns on by itself when your sprayer is ready.
- Two new tips, about the field overview and about the first field you made yourself.
- The console command `fhInfo own` lists the fields made by players.

### Changed

- The *Tips* section of the settings is now called *Player settings*, because it holds everything you choose only for yourself.
- The *Diseases and pests* box no longer appears on grass and other crops that can't get threats.
- In multiplayer the server sends the map of the fields in a more compact form, and large amounts of data are split into smaller parts, so joining a server and spraying wide areas put less load on the connection.
- The log shows how long the mod worked during the first minute of the game, so reports about lags can be checked.
- The in-game help describes the new functions, has a table of the difficulty levels and explains which fields count.

### Fixed

- **Lags after loading a savegame:** in the first seconds of the game the mod looked at whole fields at once, which could freeze the game for a moment again and again, above all on big maps and with many fields. All of this work is now split into small parts over many frames. The daily check of the fields, the map layers and the counting after spraying work the same way.
- **A farmyard built on a part of a field** no longer counts as field. The info box stays away from the yard, threats don't start there, and the yard no longer keeps the field from reaching full protection. The area in the field info leaves it out too.
- The weather of the last days was forgotten at every loading, and the weather of that moment took its place. It is now kept in the savegame.
- A field could keep showing protection that had already ended, or a wrong share of it, when it was being counted exactly at midnight or at harvest.
- The protection share was rounded up, so a field could show 90% and still not be fully protected. It is now rounded down.
- The map and minimap layers no longer disappear for a moment while they are updated.
- The area in the field info left out the part you added to a field in the game.
- With many mods installed, changing a setting of the mod searched the whole shop several times. It now remembers its own products.
- Crops that only get pests (cotton for example) or nothing at all (meadows) no longer count as unprotected against diseases: in the field info, in the farmland box, on the map and for AI helpers.
- The part you added to a field keeps its protection and threats when you harvest it starting next to the old field, and very large added parts (over 16 ha on a normal map) now count too.
- In multiplayer, a player who has not joined a farm no longer sees the fields of nobody on the map layers.
- The layer name under the minimap disappears when the mod is switched off, and the filter of the map page no longer hides colours on the minimap.
- More parts of the mod are protected against errors, so a conflict with another mod can't break the map, the minimap or the settings page.

## [1.6.0.0] - 2026-12-03

### Added

- **Tips stay until you close them:** a tip now stays at the bottom of the screen until you close it with the **left mouse button** (on a gamepad: the first button). The panel shows the button.
- **Alert style for every player:** a new row in the *Tips* section of the settings lets each player choose how alerts about threats on their fields are shown: in the panel at the bottom of the screen (default), as the small notification of the game at the top right, or not at all. It is kept in the player's profile, not in the savegame. The admin's *Threat notifications* setting still switches alerts off for everyone.
- **Destroyed crop in the field info:** the *Diseases and pests* box shows how much crop the severe stage destroyed this season, as an area and a share of the field. It starts again at zero with every new crop. Older savegames start at zero too.

### Changed

- **A section of its own in the field info:** the threats, risks and protection of the field you stand on are now in their own *Diseases and pests* box at the bottom right, like Precision Farming and other mods have, instead of inside the game's field info box. Each mod keeps its own box, so the boxes of other mods (for example soil moisture) stay as they are. The area and expected harvest of the crop's part stay in the game's field info box.
- **Alerts about threats in the tips panel:** a new threat, a threat that came from a neighbouring field and the severe stage now appear in the same panel at the bottom of the screen instead of the small notification at the top right, and stay until you close them. Several alerts are shown together. They come before tips, also when tips are switched off, and a tip that was open comes back after them. Alerts can still be switched off in the settings (*Threat notifications*).
- The protection layer on the minimap now turns on as soon as you sit in a running tractor with a sprayer of fungicide or insecticide, not only once you start spraying. It goes off again a few seconds after you stop the motor or leave the tractor. Pressing the minimap key in the meantime keeps your own choice.
- Switching the minimap layer shows its name on the screen (Protection, Diseases, Pests or off).
- **Tips come at the right moment:** apart from the welcome, general tips now come only when they fit: tips about products, checking fields, farming, weather, AI helpers and settings when you sit in a running tractor with a sprayer of fungicide or insecticide, and tips about how spraying works while you spray. Tips about a threat on your fields and about the severe stage still come anywhere.
- **Works together with Advanced Damage System:** its notifications appear in the same place at the bottom of the screen. While one of them is open, the Field Health panel waits and comes back after it, and the click that closes it does not close the Field Health panel too.
- **Weeds count only when there are many of them:** a few small weeds no longer raise the risk of threats. Weeds count once they have grown and cover a good part of the crop (about a quarter of the field), and a pest that lives on weeds, or a threat brought mainly by weeds, now starts where the weeds grow.
- The in-game help describes the new *Diseases and pests* box, the alerts in the panel that close with the left mouse button, the minimap layer that turns on with a ready sprayer and the alert style.

### Fixed

- Fields made bigger in the game, for example with a forest mulcher and a plough, now count as a whole. The game keeps the outline a field has in the map, so the new part had no threats, no protection and didn't show on the map, while Precision Farming already saw it. Field Health now adds crop next to a player's field on the same farmland to that field. A thin strip of crop along the edge is left out, so spraying the field as before still covers it.

## [1.5.0.0] - 2026-11-24

### Added

- **Tips:** short tips at the bottom of the screen, one after another at random intervals. A few general tips cover what is special about the mod (checking fields, the products, when to spray, how farming and weather change the risk, AI helpers, settings) and skip the basics of the game. When a disease or pest shows up on your fields for the first time, a tip describes it: what causes it, what it does to the crop, when it is worst, what helps it and what to spray. Other tips come at the right moment: when you sit in a running tractor with a sprayer full of fungicide or insecticide (also when the sprayer was attached by hand with a mod), when you start spraying a field and when a threat reaches the severe stage. Each tip is shown once. A new **Tips** section in the settings lets every player turn them on or off, choose how often they come and start them over. The tip history is kept in the player's profile, not in the savegame.
- New setting **Protection from growth stage** (section *Spraying and protection*): a crop ready to harvest gets no new threats, and threats already on it stop developing and no longer destroy crop, even on a field that was never sprayed. Nobody sprays a field that is about to be harvested. It is on by default, also in older savegames, and can start from flowering instead or be switched off. AI helpers don't spray such fields, and the map and the farmland box show them as protected.
- New **Crops** section in the settings: the admin can switch off threats for any crop of the map that can get them. Threats already on such a crop end the next day. Crops of mod maps are listed too.
- While you spray fungicide or insecticide and the minimap layer is off, the protection layer turns on by itself and goes off again a few seconds after spraying. Pressing the minimap key while spraying keeps your own choice.

### Changed

- The map and the minimap only show fields with a crop that can get threats. Meadows, grass, catch crops, bananas and coffee and crops switched off in the settings are no longer drawn as unprotected fields. On a field split into several crops only the part with the season's crop is drawn.
- On a split field, a crop that cannot get threats (for example grass on part of the field) no longer holds the season against a crop that can.
- The in-game help and the README now say clearly that you don't have to spray in advance: spraying after the notification is enough, a sick crop looks normal and only the severe stage destroys small patches. They also point to *Threat limit per farm*, *One spray for both* and the new Crops section.

### Fixed

- Spraying also counted cells next to the boom that never got any liquid, so a field could show as fully protected with thin unsprayed strips between passes or at its edges. Now a cell only counts when the boom really covers part of it.

## [1.4.1.0] - 2026-11-05

### Changed

- Bananas and coffee of the Beans & Alpacas DLC no longer get threats of this mod. The DLC has its own diseases for them, so they were getting two disease systems at once.

### Fixed

- Fungicide did not cure the banana and coffee diseases of the Beans & Alpacas DLC. The DLC uses a fungicide of the same name, and the mod kept its spraying from reaching the DLC. Now the mod leaves a fungicide or insecticide of a DLC or another mod working as it was made to, and only adds its own protection on top. The bottles and canisters of this mod and the fungicide of the DLC can be used for both.

## [1.4.0.0] - 2026-11-05

### Added

- New setting **Spraying before sowing** (off by default): spraying a bare field after the harvest protects the next crop. Without it, spraying counts from one day before sowing.
- New setting **One spray for both** (off by default): fungicide or insecticide alone cures and protects against diseases and pests at once, for players who don't want to spray the same field twice. AI helpers then spray until both kinds of protection are there.
- Fields split into parts with different crops are handled properly. The crop that started the season keeps the field while it still grows anywhere on it. Threats, crop damage and the protection share only count its parts, so you don't have to spray the other crop or bare strips. When it is harvested, the other crop takes over the field and keeps its spraying.
- A clear warning in the log when the game could not register fungicide or insecticide because other mods already use all 255 fill types.

### Changed

- The expected harvest in the field info only counts the part of the field with that crop.
- The spraying tips in the in-game help match the new settings.

### Fixed

- After discing or sowing, the mod could still see the old crop for a long time, because the game refreshes its field data only now and then. The field info then showed a risk from weeds or stubble of the old crop on a freshly sown field. Fields are now read directly.
- Spraying right after sowing was lost when the mod noticed the sowing a moment later.
- A field whose own spot was bare (a path, or sown only in part) looked empty, and spraying it didn't count.
- On a crop that had only just come up, stubble and rolling were judged from one or two spots of the field.
- Clicking the Field Health tab in the settings could open the page of another mod (e.g. Mud System) when several mods add their own tabs.

## [1.3.0.0] - 2026-11-01

### Added

- The settings have their own **Field Health** tab in ESC > Settings, split into sections: General, Chance of threats, Development of threats, Spraying and protection, Prices and Display.
- New settings, 31 in total:
  - **Diseases** and **Pests**: switch each kind of threat off on its own. Threats of that kind disappear from your fields the next day.
  - **Calm start**: no new threats in the first year or the first two years of the game, so you can get your farm going first.
  - **Precision Farming data**: decide whether its nitrogen, pH and soil maps change the risk.
  - **AI sprays only where needed**: turn it off and AI helpers spray the whole field with fungicide and insecticide.
  - **Risk in the field info**: hide the risk lines to keep the field info box short.

### Changed

- The first setting now switches off the whole mod: no new threats, existing ones stop, the field info, the field details on the map and the minimap show nothing of the mod, and AI helpers spray like without it. Your field data is kept for when you switch it back on.

### Fixed

- On dedicated servers players couldn't see the settings, because they were in the game's Game tab, which only admins see. Now every player sees them, and only the admin can change them.
- When several mods add their own settings tabs, the row of tabs gets slightly smaller text so it fits on the screen instead of running over the buttons on the sides.

## [1.2.1.0] - 2026-10-29

### Changed

- Bottles and canisters have simpler collisions with a flat bottom and straight sides: 24 points instead of 96. They are lighter for the physics and stand straight on concrete instead of leaning.
- Realistic weight of the full bottles and canisters: 1.1 kg for the 1 l bottle, 5.4 kg for the 5 l canister and 21.2 kg for the 20 l canister.

### Fixed

- A thrown bottle can now fall over, and a canister lying on its side stays there instead of standing up again by itself. The centre of mass was too low and every turn was slowed down.

## [1.2.0.0] - 2026-10-29

### Added

- Ukrainian, Turkish, Dutch, Danish, Swedish, Norwegian and Finnish. The mod now speaks 20 languages, and every one of them has the full in-game help.
- The tables of the in-game help in German, French and Russian. Other languages still show the English tables.

### Changed

- The daily check of infected fields is much lighter: the mod works out the cells of a field once instead of every time. On maps with big fields this removes short stutters at midnight.
- Multiplayer data goes out in smaller pieces, and a player who asks for the full state again gets it at most every 10 seconds.
- The XML files of the bottles and canisters point to the GIANTS schema, so XML editors can check them.

### Fixed

- The spray of fungicide and insecticide is now visible on every sprayer. Before, most sprayers from mods and some base game sprayers treated the field without showing any spray.
- Multiplayer: a player who joined while someone was spraying could see an incomplete map (protection or threats missing) until those spots changed again.
- If the data of the mod in a savegame cannot be read, or was saved by a newer version of the mod, the mod stays off for that session and leaves the data as it is instead of overwriting it.
- A savegame file edited by hand no longer stops loading at its first broken entry. The readable entries are kept.
- An error that repeats is written to the log three times at most instead of every frame.
- Right after loading, an AI sprayer with fungicide or insecticide no longer treats fields the mod has not checked yet as done.
- English help: the part about the field info box uses the same names as the box ("Disease protection", "Pest protection", "severe").
- Long words in the help tables are broken properly and no longer run into the next column.

## [1.1.0.0] - 2026-10-27

### Added

- Translations into French, German, Spanish (Spain and Latin America), Portuguese (Portugal and Brazil), Italian, Russian, Czech, Romanian and Hungarian: field info, map, minimap, notifications, settings with their descriptions, shop items and all pages of the in-game help. In these languages the tables of the help are still in English.

### Fixed

- The Polish description of the setting "Influence of weather" now uses the same option names as the setting itself.

## [1.0.0.0] - 2026-10-27

The first public release.

### Added

- 44 crop threats: 24 diseases fought with fungicide and 20 pests fought with insecticide, each with its own crops, months, growth stages and weather.
- An infection pressure that depends on how you farm (rotation, plowing, liming, mulching, fertilizing, weed control) and on the weather of the last days.
- Outbreaks as irregular patches that grow, spread downwind and can move to a touching player field; crop damage only in the high stage.
- Fungicide and insecticide in 1 l bottles and 5 l and 20 l canisters of two brands, Opryskex and MST; one spray cures and protects a field until harvest.
- A map page "Crop protection" with five layers, a minimap layer (Left Alt + \\), field info lines, farmland info and notifications.
- 25 settings in the game menu, Precision Farming support, onions of the Highlands Fishing DLC, full in-game help, English and Polish, multiplayer.

[1.7.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.7.0.0
[1.6.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.6.0.0
[1.5.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.5.0.0
[1.4.1.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.4.1.0
[1.4.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.4.0.0
[1.3.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.3.0.0
[1.2.1.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.2.1.0
[1.2.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.2.0.0
[1.1.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.1.0.0
[1.0.0.0]: https://github.com/MatrikSky/Field_Health_-_Crop_Diseases_-_Pests/releases/tag/v1.0.0.0
