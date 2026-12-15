////////////////////////////////////////////////////////////////////////
// Crystal Server - an opensource roleplaying game
////////////////////////////////////////////////////////////////////////
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
////////////////////////////////////////////////////////////////////////

#include "game/zones/world_areas.hpp"

#include "lib/di/container.hpp"

WorldAreas &WorldAreas::getInstance() {
	static WorldAreas instance;
	return instance;
}

void WorldAreas::clear() {
	areas_.clear();
	pendingRects_.clear();
	bySub_.clear();
	boxes_.clear();
	cityBoxes_.clear();
	blocks_.clear();
	rasterTiles_ = 0;
	ready_ = false;
}

bool WorldAreas::addArea(uint16_t subId, uint16_t mainId, const std::string &name, uint16_t floors, bool approx, const std::vector<uint16_t> &rectsFlat) {
	if (subId == 0 || bySub_.contains(subId) || areas_.size() >= 0xFFFE) {
		return false;
	}
	const auto idx = static_cast<uint16_t>(areas_.size());
	Area a;
	a.subId = subId;
	a.mainId = mainId;
	a.floors = floors;
	a.approx = approx;
	a.name = name;
	areas_.push_back(std::move(a));
	bySub_[subId] = idx;
	if (approx) {
		// An approximate area is a list of boxes on its own floors, scanned after the exact layer.
		for (size_t i = 0; i + 3 < rectsFlat.size(); i += 4) {
			boxes_.push_back(Box { rectsFlat[i], rectsFlat[i + 1], rectsFlat[i + 2], rectsFlat[i + 3], floors, idx, false, true });
		}
		pendingRects_.emplace_back();
	} else {
		pendingRects_.push_back(rectsFlat);
	}
	ready_ = false;
	return true;
}

bool WorldAreas::addBox(uint16_t subId, uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint16_t floors, bool city) {
	const auto it = bySub_.find(subId);
	if (it == bySub_.end() || x2 < x1 || y2 < y1) {
		return false;
	}
	boxes_.push_back(Box { x1, y1, x2, y2, floors, it->second, city, false });
	ready_ = false;
	return true;
}

bool WorldAreas::setCity(uint16_t subId, bool city) {
	const auto it = bySub_.find(subId);
	if (it == bySub_.end()) {
		return false;
	}
	areas_[it->second].city = city;
	return true;
}

void WorldAreas::build() {
	blocks_.clear();
	rasterTiles_ = 0;
	for (size_t idx = 0; idx < areas_.size() && idx < pendingRects_.size(); ++idx) {
		const auto &r = pendingRects_[idx];
		uint32_t tiles = 0;
		for (size_t i = 0; i + 3 < r.size(); i += 4) {
			const uint16_t x1 = r[i], y1 = r[i + 1], x2 = r[i + 2], y2 = r[i + 3];
			if (x2 < x1 || y2 < y1) {
				continue;
			}
			for (uint32_t y = y1; y <= y2; ++y) {
				for (uint32_t x = x1; x <= x2; ++x) {
					auto &block = blocks_[blockKey(static_cast<uint16_t>(x), static_cast<uint16_t>(y))];
					if (!block) {
						block = std::make_unique<Block>();
						block->fill(0);
					}
					auto &cell = (*block)[((y & (BLOCK_SIZE - 1)) << BLOCK_SHIFT) | (x & (BLOCK_SIZE - 1))];
					// The client footprints are disjoint; if two ever overlap the first registered
					// keeps the tile, the same answer the Lua first-match scan gives.
					if (cell == 0) {
						cell = static_cast<uint16_t>(idx + 1);
						++tiles;
						++rasterTiles_;
					}
				}
			}
		}
		areas_[idx].tiles = tiles;
	}
	pendingRects_.assign(areas_.size(), {});
	// Extras of exact areas before approximate boxes (DiscoverySystem.findSubarea order).
	std::stable_sort(boxes_.begin(), boxes_.end(), [](const Box &a, const Box &b) { return !a.approx && b.approx; });
	cityBoxes_.clear();
	for (const auto &b : boxes_) {
		// An approximate city (Farmine) has no raster footprint: its own boxes are the city.
		if (b.city || (b.approx && areas_[b.areaIdx].city)) {
			cityBoxes_.push_back(b);
		}
	}
	++generation_;
	ready_ = true;
	size_t cities = 0;
	for (const auto &a : areas_) {
		cities += a.city ? 1 : 0;
	}
	g_logger().info("[WORLD_AREA] index built gen={} areas={} cities={} boxes={} cityBoxes={} rasterTiles={} blocks={}", generation_, areas_.size(), cities, boxes_.size(), cityBoxes_.size(), rasterTiles_, blocks_.size());
}

uint16_t WorldAreas::rasterAt(uint16_t x, uint16_t y) const {
	const auto it = blocks_.find(blockKey(x, y));
	if (it == blocks_.end()) {
		return 0;
	}
	return (*it->second)[((y & (BLOCK_SIZE - 1)) << BLOCK_SHIFT) | (x & (BLOCK_SIZE - 1))];
}

const WorldAreas::Area* WorldAreas::find(const Position &pos) const {
	if (!ready_ || pos.z > 15) {
		return nullptr;
	}
	const uint16_t zbit = static_cast<uint16_t>(1u << pos.z);
	if (const uint16_t r = rasterAt(pos.x, pos.y); r != 0) {
		const auto &a = areas_[r - 1];
		if (a.floors & zbit) {
			return &a;
		}
	}
	for (const auto &b : boxes_) {
		if ((b.floors & zbit) && pos.x >= b.x1 && pos.x <= b.x2 && pos.y >= b.y1 && pos.y <= b.y2) {
			return &areas_[b.areaIdx];
		}
	}
	return nullptr;
}

bool WorldAreas::isCity(const Position &pos) const {
	if (!ready_ || pos.z > 15) {
		return false;
	}
	const uint16_t zbit = static_cast<uint16_t>(1u << pos.z);
	if (const uint16_t r = rasterAt(pos.x, pos.y); r != 0) {
		const auto &a = areas_[r - 1];
		if (a.city && (a.floors & zbit)) {
			return true;
		}
	}
	for (const auto &b : cityBoxes_) {
		if ((b.floors & zbit) && pos.x >= b.x1 && pos.x <= b.x2 && pos.y >= b.y1 && pos.y <= b.y2) {
			return true;
		}
	}
	return false;
}

const WorldAreas::Area* WorldAreas::bySubId(uint16_t subId) const {
	const auto it = bySub_.find(subId);
	return it == bySub_.end() ? nullptr : &areas_[it->second];
}
