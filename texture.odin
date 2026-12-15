package ustx

import "core:math"
import "core:math/linalg"
import "core:strings"
//
// Do not change UV_TILE_SIZE to a value above 255, or it can't be
// represented in a u8 which is assumed in other parts of the code
// already.
//
// Feasible values: 128, 160, 192, 224.
//
// We cannot represent 256 despite the range of u8 because of how UV
// coordinates work (they are edges between the pixels, hence +1 in
// range).
//
UV_TILE_SIZE :: 192
UV_Tile :: [UV_TILE_SIZE][UV_TILE_SIZE]u8

UV_Tile_Kind :: enum u8 {
	Diffuse,
	Normal,
	Occlusion,
	Reflection,
	Emission,
}
//
// We map to int instead of u8 so that the max (excl.) of diffuse can be
// 256 for consistency in behaviour.
//
@(rodata)
UV_TILE_KIND_PALETTE_INDICES := [UV_Tile_Kind][2]int {
	.Diffuse    = {TINTS_FIRST, COLORSPACE_SIZE},
	.Normal     = {NORMALS_FIRST, GREYS_FIRST},
	.Occlusion  = {GREYS_FIRST, TINTS_FIRST},
	.Reflection = {GREYS_FIRST, TINTS_FIRST},
	.Emission   = {GREYS_FIRST, TINTS_FIRST},
}
//
// In order to support tiling textures we need to work out for each
// "surface" how we expect to draw it. A surface here is some combination
// of triangles which should share a projection. In order to draw onto
// some triangle positioned in 3d space we need to map angles along the
// triangle surface to rows and columns in the texels.
//
// 1. Set two axis in 3D space each mapping to rows and columns, we'll
//    call them `s` and `t`. The relationship between the x, y & z
//    components (ratio) tells you the angle of the projection, and the
//    length of the vector tells you the scale of the projection, i.e.
//    each axis defines texels per meter along some arrow in space.
//
// 2. For each axis, we need an offset as well which offsets the
//    projection by N texels along either axis.
//
// 3. Wherever a material is rendered rather than a UV mapped texel, the
//    materials tiles (normal, reflection, ..) replace the ones belonging
//    to the mesh itself. With ONE EXCEPTION! Occlusion needs to
//    represent both the material and the mesh. So we will multiply the
//    values.
//
// MESH_MAX_SURFACES describes how many unique texture projections we
// permit per mesh, i.e. angle + scale.
//
MESH_MAX_SURFACES :: 32
MESH_MIN_SURFACE_ANGLE :: 30 * math.RAD_PER_DEG
Surface :: struct #packed {
	s_axis:   Position3D,
	t_axis:   Position3D,
	s_offset: f32le,
	t_offset: f32le,
}
SURFACE_MIN_TEXELS_PER_METER :: 8
SURFACE_MAX_TEXELS_PER_METER :: 256

mesh_surface_is_valid :: proc(surf: Surface) -> bool {
	if math.is_nan(surf.s_offset) do return false
	if math.is_nan(surf.t_offset) do return false
	if surf.s_offset < 0 || surf.s_offset >= UV_TILE_SIZE do return false
	if surf.t_offset < 0 || surf.t_offset >= UV_TILE_SIZE do return false

	s_len := linalg.length(surf.s_axis)
	t_len := linalg.length(surf.t_axis)
	if math.is_nan(s_len) do return false
	if math.is_nan(t_len) do return false
	//
	// Minimum and maximal scaling of texel to meters.
	//
	if s_len < SURFACE_MIN_TEXELS_PER_METER do return false
	if s_len > SURFACE_MAX_TEXELS_PER_METER do return false
	if t_len < SURFACE_MIN_TEXELS_PER_METER do return false
	if t_len > SURFACE_MAX_TEXELS_PER_METER do return false
	//
	// A surface projection of a texture s * t is some kind of
	// parallelogram version of the square texture. We can't have too small
	// of an angle between s & t  because it will squeeze the texture into
	// stripes, hence MESH_MIN_SURFACE_ANGLE.
	//
	area_actual := linalg.length(linalg.cross(surf.s_axis, surf.t_axis))
	area_min := s_len * t_len * math.sin(f32le(MESH_MIN_SURFACE_ANGLE))

	if area_actual < area_min do return false

	return true
}

MESH_SKIN_TITLE_LENGTH :: 24
Mesh_Skin_Title :: [MESH_SKIN_TITLE_LENGTH]u8
Mesh_Skin_Index :: struct {
	title: Mesh_Skin_Title,
	tiles: [UV_Tile_Kind]u8, // each skin maps to one tile of each kind
}

MESH_NUM_UV_TILE_KINDS :: len(UV_Tile_Kind)
MESH_MIN_UV_TILES :: len(UV_Tile_Kind)
MESH_MAX_UV_TILES :: PNG_MAX_TILES_HORIZONTAL * PNG_MAX_TILES_VERTICAL

mesh_skin_title_from_string :: proc(str: string) -> (title: Mesh_Skin_Title, ok: bool) {
	if len(str) == 0 || len(str) > MESH_SKIN_TITLE_LENGTH {
		return {}, false
	}

	for r in str {
		if !mesh_skin_title_character_is_valid(r) {
			return {}, false
		}
	}

	copy(title[:], str)

	return title, true
}

mesh_skin_title_to_string :: proc(title: ^Mesh_Skin_Title) -> string {
	return strings.truncate_to_byte(string(title[:]), 0)
}

mesh_skin_title_is_valid :: proc(title: ^Mesh_Skin_Title) -> bool {
	str := strings.truncate_to_byte(string(title[:]), 0)

	if len(str) == 0 || len(str) > MESH_SKIN_TITLE_LENGTH {
		return false
	}

	for r in str {
		if !mesh_skin_title_character_is_valid(r) {
			return false
		}
	}

	for c in title[len(str):] {
		//
		// No further content after the first zero.
		//
		if c != 0 do return false
	}

	return true
}

@(private)
mesh_skin_title_character_is_valid :: proc(r: rune) -> bool {
	switch r {
	case 'A' ..= 'Z':
		return true
	case '0' ..= '9':
		return true
	case '_':
		return true
	case:
		return false
	}
}
