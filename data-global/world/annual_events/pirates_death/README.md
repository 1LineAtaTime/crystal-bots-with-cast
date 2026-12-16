# Annual Events - A Pirate's Death to Me

The map of A Pirate's Death to Me, the Ghost Captain's world
task (Friday -> Monday when the Friday is the 18th-23rd of a month). The script is
`data/scripts/seasonal/events/pirates_death.lua`.

## What Crystal's map already has

| place | where | on `world.otbm` |
|---|---|---|
| Smaralda's spot south of the Thais lighthouse | 32228-32236 x 32291-32298, floor 7 | grass and bushes; her house (the red outline on the floor-7 minimap) is **not** there |
| the Ghost Captain's cave under Calcanea | 32158-32178 x 32298-32319, floor 8 | **no tile** (earth fill at the south edge) |
| the ghost ship | 32188-32226 x 32300-32322, floors 11-14 | **no tile** |

Checked with a tile dump of the box (research notes: `<workspace>\research\pirates_death\`).

## Credits and sources

- Neither the cave nor the ship is in any map file found (Crystal Server, OpenTibiaBR and other the community, GitHub
  code search, the community; every "ghost ship" hit was the permanent ship near Darashia). Both are **hand-mapped from the
  tibia-map-data minimap** (`tibiamaps/tibia-map-data`, `data/floor-08-map.png`,
  `floor-11..14-map.png`, MIT), checked against the official quest details pictures (`Quest3.jpg`, the lever and the
  plates; `Upper_deck_2.png` and `A_Pirate's_Death_to_Me_Trapped_Soul_Spark.png`, the core in its bone cage;
  `Pwq1.jpg`, the purple flame and its charging plank) and the middle-deck minimap marks on the official quest details.
- The NPC lines: the official Smaralda dialogue, the official Ghost Captain dialogue and s2ward/tibia
  `data/npcs/text/Thais/Smaralda.txt`. The guide book: A Pirate's Death to Me (Book).

## Files

| file | what |
|---|---|
| `ship.lua` | the cave (floor 8) and the ship (floors 11-14), generated: `{ x, y, z, ground, item... }` per tile, 1835 tiles |

## The map

| floor | what | minimap colour -> tile |
|---|---|---|
| 8 | the cave: a pool to the north, the corridor with the Ghost Captain, the hall, four glowing switches in the south row with the lever block at their west end, a niche in the east wall (the way back) | 121 cave floor 351-355, 114 rock 4427, 51 water 4597-4602, 129 glowing switch 10145, 186 lever block (floor + lever 2772) / rock, 210 the way back (floor + magic forcefield 1949) |
| 11 | the captain's cabin (the second Ghost Captain) | 121 deck 12129, 186 ship walls, 210 trapdoor 432 |
| 12 | the upper deck: the Ship Core in its bone cage, the telescopes on the north rail (placed by the script), the bats' lanes north of the rail (tiles without ground) | 121 deck, 186 ship walls / masts, 129 the core's tile, 86 dark 12158, 210 ladder 1948 / trapdoor |
| 13 | the middle deck: the purple flame at the bow's west corner and its charging plank, the three shrines, five iron grates, six spectral vortices | 129 iron grate 12065 (Rock (Grate): map colour 129); a black hole in the deck = a spectral vortex (deck + 12135, the vortex has no map colour) |
| 14 | the lowest deck, afloat (the sea around it); the ghost duster and the emergency kit in the north-east corner | 51 sea, 121 deck |

Ship walls: the hull and the cabin walls are picked per tile from which neighbours are deck, using the most common
ship wall for that pattern on every ship of Crystal's `world.otbm` (`RAILS8` / `RAILS4` in the tool). A red tile with
deck on all four sides is a mast (1748), the masts line up through floors 12-14 at x 32201, 32209 and 32217 (and 32217
through the cabin on floor 11, where it stands with no floor beside it and is left out).

Floor changes: each yellow pair is a ladder (1948) on the lower floor and a trapdoor (432) on the upper one; the tool
checks that every ladder lands on a walkable tile one floor up, one tile south (`Position:moveUpstairs`).

The script builds every tile at the event's activation (a live start needs no reboot) and keeps them for the rest of
the process; nothing leads there but Smaralda's crystal ball and the lever (both refuse bots), and a login there
outside a journey lands in the cave (or at the lighthouse when the event is not running).

Smaralda's house is put up by the script while the event runs: stone walls 1450-1452 (map colour 186, the red
outline) around 32228-32233 x 32291-32298 with the door gap at 32233,32296, the bushes inside moved aside and put back
afterwards, the crystal ball (9105) and two glowing switches inside.
