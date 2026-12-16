-- Generated from the tibia-map-data minimap (floor 11): Last Creep
-- Standing, Kurik's illusionist stage under Casper's room, real coordinates.
-- Rows: { y, x0, codes } on floor 11. Codes: f central floor, w white start floor, s side room, T teleporter,
-- D dummy, x wall, space = nothing. Tiles: D=16, T=8, f=356, s=392, w=9, x=328.
return {
	z = 11,
	center = { 33261, 32358 },
	-- direction -> teleporter tile, side room centre and box (x1, y1, x2, y2)
	gates = {
		N = { tp = { 33261, 32348 }, room = { 33261, 32342 }, box = { 33258, 32339, 33264, 32345 } }, -- Carniphila
		NE = { tp = { 33270, 32349 }, room = { 33276, 32343 }, box = { 33273, 32340, 33279, 32346 } }, -- Quara Hydromancer
		E = { tp = { 33271, 32358 }, room = { 33277, 32358 }, box = { 33274, 32355, 33280, 32361 } }, -- Lost Soul
		SE = { tp = { 33270, 32367 }, room = { 33276, 32373 }, box = { 33273, 32370, 33279, 32376 } }, -- Blightwalker
		S = { tp = { 33261, 32368 }, room = { 33261, 32374 }, box = { 33258, 32371, 33264, 32377 } }, -- Mutated Rat
		SW = { tp = { 33252, 32367 }, room = { 33246, 32373 }, box = { 33243, 32370, 33249, 32376 } }, -- Zombie
		W = { tp = { 33251, 32358 }, room = { 33245, 32358 }, box = { 33242, 32355, 33248, 32361 } }, -- Nightstalker
		NW = { tp = { 33252, 32349 }, room = { 33246, 32343 }, box = { 33243, 32340, 33249, 32346 } }, -- Pharaoh
	},
	-- dummy tile -> direction
	dummies = {
		{ 33253, 32348, "NW" },
		{ 33259, 32348, "N" },
		{ 33263, 32348, "N" },
		{ 33269, 32348, "NE" },
		{ 33251, 32350, "NW" },
		{ 33271, 32350, "NE" },
		{ 33251, 32356, "W" },
		{ 33271, 32356, "E" },
		{ 33251, 32360, "W" },
		{ 33271, 32360, "E" },
		{ 33251, 32366, "SW" },
		{ 33271, 32366, "SE" },
		{ 33253, 32368, "SW" },
		{ 33259, 32368, "S" },
		{ 33263, 32368, "S" },
		{ 33269, 32368, "SE" },
	},
	rows = {
		{ 32338, 33257, "xxxxxxxxx" },
		{ 32339, 33242, "xxxxxxxxx      xsssssssx      xxxxxxxxx" },
		{ 32340, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32341, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32342, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32343, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32344, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32345, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32346, 33242, "xsssssssx      xxxxxxxxx      xsssssssx" },
		{ 32347, 33242, "xxxxxxxxx        xxxxx        xxxxxxxxx" },
		{ 32348, 33251, "xxDxxxxxDfTfDxxxxxDxx" },
		{ 32349, 33251, "xTfffffffffffffffffTx" },
		{ 32350, 33251, "DfffffffffffffffffffD" },
		{ 32351, 33251, "xfffffffffffffffffffx" },
		{ 32352, 33251, "xfffffffffffffffffffx" },
		{ 32353, 33251, "xfffffffffffffffffffx" },
		{ 32354, 33241, "xxxxxxxxx xfffffffffffffffffffx xxxxxxxxx" },
		{ 32355, 33241, "xsssssssx xfffffffffffffffffffx xsssssssx" },
		{ 32356, 33241, "xsssssssxxDfffffffffffffffffffDxxsssssssx" },
		{ 32357, 33241, "xsssssssxxfffffffffwwwfffffffffxxsssssssx" },
		{ 32358, 33241, "xsssssssxxTffffffffwwwffffffffTxxsssssssx" },
		{ 32359, 33241, "xsssssssxxfffffffffwwwfffffffffxxsssssssx" },
		{ 32360, 33241, "xsssssssxxDfffffffffffffffffffDxxsssssssx" },
		{ 32361, 33241, "xsssssssx xfffffffffffffffffffx xsssssssx" },
		{ 32362, 33241, "xxxxxxxxx xfffffffffffffffffffx xxxxxxxxx" },
		{ 32363, 33251, "xfffffffffffffffffffx" },
		{ 32364, 33251, "xfffffffffffffffffffx" },
		{ 32365, 33251, "xfffffffffffffffffffx" },
		{ 32366, 33251, "DfffffffffffffffffffD" },
		{ 32367, 33251, "xTfffffffffffffffffTx" },
		{ 32368, 33251, "xxDxxxxxDfTfDxxxxxDxx" },
		{ 32369, 33242, "xxxxxxxxx        xxxxx        xxxxxxxxx" },
		{ 32370, 33242, "xsssssssx      xxxxxxxxx      xsssssssx" },
		{ 32371, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32372, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32373, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32374, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32375, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32376, 33242, "xsssssssx      xsssssssx      xsssssssx" },
		{ 32377, 33242, "xxxxxxxxx      xsssssssx      xxxxxxxxx" },
		{ 32378, 33257, "xxxxxxxxx" },
	},
}
