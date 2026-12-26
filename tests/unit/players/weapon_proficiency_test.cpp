#include "pch.hpp"

#include <boost/ut.hpp>

#include "creatures/players/player.hpp"
#include "creatures/players/proficiencies/proficiencies.hpp"

using namespace boost::ut;

suite<"weapon_proficiency"> weaponProficiencyTest = [] {
	test("a level is reached exactly at its experience") = [] {
		expect(eq(Proficiencies::getLevelByExperience(0, PROFICIENCY_TRACK_STANDARD), uint8_t { 0 }));
		for (const auto track : { PROFICIENCY_TRACK_STANDARD, PROFICIENCY_TRACK_KNIGHT, PROFICIENCY_TRACK_CROSSBOW }) {
			for (uint8_t level = 1; level <= WEAPON_PROFICIENCY_MAX_LEVEL; ++level) {
				const uint32_t experience = WEAPON_PROFICIENCY_LEVEL_EXPERIENCE[track][level - 1];
				expect(eq(Proficiencies::getLevelByExperience(experience, track), level));
				expect(eq(Proficiencies::getLevelByExperience(experience - 1, track), static_cast<uint8_t>(level - 1)));
			}
			expect(eq(Proficiencies::getLevelByExperience(std::numeric_limits<uint32_t>::max(), track), WEAPON_PROFICIENCY_MAX_LEVEL));
		}
	};

	test("knight weapons and crossbows need less experience") = [] {
		// Level 7 takes 30, 20 and 10 million
		expect(eq(Proficiencies::getLevelByExperience(20000000, PROFICIENCY_TRACK_STANDARD), uint8_t { 6 }));
		expect(eq(Proficiencies::getLevelByExperience(20000000, PROFICIENCY_TRACK_KNIGHT), uint8_t { 7 }));
		expect(eq(Proficiencies::getLevelByExperience(20000000, PROFICIENCY_TRACK_CROSSBOW), uint8_t { 8 }));
	};

	test("mastery is two levels above the tree") = [] {
		expect(!Proficiencies::isMastered(4, 3));
		expect(Proficiencies::isMastered(5, 3));
		expect(!Proficiencies::isMastered(8, 7));
		expect(Proficiencies::isMastered(9, 7));
	};

	test("a perk slot must be in the tree") = [] {
		WeaponProficiencyStruct tree(1, 2);
		ProficiencyLevelStruct first(1, 2);
		first.proficiencyDataPerks.emplace_back(uint8_t { 1 }, PROFICIENCY_PERK_ATTACK_DAMAGE, 1.0f);
		first.proficiencyDataPerks.emplace_back(uint8_t { 2 }, PROFICIENCY_PERK_DEFENSE, 1.0f);
		ProficiencyLevelStruct second(2, 1);
		second.proficiencyDataPerks.emplace_back(uint8_t { 1 }, PROFICIENCY_PERK_LIFE_LEECH, 0.01f);
		tree.proficiencyDataLevel = { first, second };

		expect(Proficiencies::hasPerkSlot(tree, 1, 1));
		expect(Proficiencies::hasPerkSlot(tree, 1, 2));
		expect(Proficiencies::hasPerkSlot(tree, 2, 1));
		expect(!Proficiencies::hasPerkSlot(tree, 2, 2));
		expect(!Proficiencies::hasPerkSlot(tree, 3, 1));
		expect(!Proficiencies::hasPerkSlot(tree, 0, 1));
		expect(!Proficiencies::hasPerkSlot(tree, 1, 0));
	};

	test("influenced creatures give 10% more per stack") = [] {
		// Stacks 0-5, then fiendish
		static constexpr uint32_t table[6][7] = {
			{ 1, 1, 1, 1, 1, 1, 2 },
			{ 30, 33, 36, 39, 42, 45, 75 },
			{ 70, 77, 84, 91, 98, 105, 175 },
			{ 100, 110, 120, 130, 140, 150, 250 },
			{ 165, 181, 198, 214, 230, 247, 412 },
			{ 240, 264, 288, 312, 336, 360, 600 },
		};
		for (const auto &row : table) {
			expect(eq(Proficiencies::applyForgeBonus(row[0], ForgeClassifications_t::FORGE_NORMAL_MONSTER, 0), row[0]));
			for (uint16_t stack = 1; stack <= 5; ++stack) {
				expect(eq(Proficiencies::applyForgeBonus(row[0], ForgeClassifications_t::FORGE_INFLUENCED_MONSTER, stack), row[stack]));
			}
			expect(eq(Proficiencies::applyForgeBonus(row[0], ForgeClassifications_t::FORGE_FIENDISH_MONSTER, 15), row[6]));
		}
	};

	test("picked and shaped slots are found by level and position") = [] {
		WeaponProficiencyData data;
		data.activePerks = { { 1, 2 }, { 3, 1 } };
		data.modifiedSlots = { { 3, 1, PROFICIENCY_PERK_ATTACK_DAMAGE, 0 } };
		expect(data.isPerkActive(1, 2) && data.isPerkActive(3, 1));
		expect(!data.isPerkActive(2, 1) && !data.isPerkActive(1, 1));
		expect(data.isSlotShaped(3, 1));
		expect(!data.isSlotShaped(1, 2));
	};
};
