package ustx

import "core:math"
import "core:math/linalg"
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
	Opacity,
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
	.Opacity    = {GREYS_FIRST, TINTS_FIRST},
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
	s_axis:   Vector3D,
	t_axis:   Vector3D,
	s_offset: f32,
	t_offset: f32,
	material: u8,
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
	area_min := s_len * t_len * math.sin(f32(MESH_MIN_SURFACE_ANGLE))

	if area_actual < area_min do return false

	return true
}

Skin :: struct {
	title: Mesh_Component_Title,
	tiles: [UV_Tile_Kind]u8, // each skin maps to one tile of each kind
}

MESH_NUM_UV_TILE_KINDS :: len(UV_Tile_Kind)
MESH_MIN_UV_TILES :: len(UV_Tile_Kind)
MESH_MAX_UV_TILES :: PNG_MAX_TILES_HORIZONTAL * PNG_MAX_TILES_VERTICAL

mesh_tint_at_texel :: proc(mesh: ^Mesh, skin_idx: int, x: int, y: int) -> int {
	plte_idx := int(mesh_skin_uv_tile_of_kind(mesh, skin_idx, .Diffuse)[y][x])

	return plte_idx - TINTS_FIRST
}
//
// Barycentric Coordinates
// --------------------------------------------------
// These are weights which tell us "where on a triangle" something
// happened, e.g. a ray was cast, or a collision took place.
//
// Imagine a triangle with corners { A, B, C }:
// * { 1, 0, 0 } describes exactly the corner A
// * { 0, 0, 1 } describes exactly the corner C
// * { 0.5, 0.5, 0} describes a position halfway on the edge between A & B
// * { 0.333, 0.333, 0.333 } describes the center of the triangle
//
// The values must always add up to 1.
//
// Since the UV map also has 3 corners this can be easily used to look up
// which texel of a skin is rendered at a particular coordinate of a
// triangle face.
//
mesh_tint_on_face :: proc(
	mesh: ^Mesh,
	skin_idx: int,
	face: Triangle,
	barycentric_coordinates: [3]f32,
) -> (
	tint: int,
	ok: bool,
) {
	//
	// If this face uses a surface texture, we will exit early.
	//
	if face.surface != 0 do return 0, false

	uv: [2]f32

	for corner_uv, corner_idx in face.uvs {
		//
		// This is equivalent to what the GPU does en masse in order to
		// render the texture across a triangle.
		//
		uv += [2]f32{f32(corner_uv.x), f32(corner_uv.y)} * barycentric_coordinates[corner_idx]
	}
	//
	// UVs run *between* texels as 0..192 (193 lines between 192 texels),
	// which means "index" 0 belongs to the 0th texel and 192 belongs to
	// the last texel, hence the floor & clamp.
	//
	x := clamp(int(math.floor(uv.x)), 0, UV_TILE_SIZE - 1)
	y := clamp(int(math.floor(uv.y)), 0, UV_TILE_SIZE - 1)

	return mesh_tint_at_texel(mesh, skin_idx, x, y), true
}

mesh_tile_to_rgba :: proc(mesh: ^Mesh, tile_idx: int, buf: [][4]u8) {
	//
	// We will return RGBA because in most instances by the time we hand
	// it over to GPU code (WebGPU, Vulkan, ...) we will have to use a
	// 4-channel format anyway (or it will pad it itself).
	//
	palette := mesh_palette(mesh)

	for row, y in mesh.tiles[tile_idx] {
		for plte_idx, x in row {
			rgb := palette[plte_idx]
			buf[y * UV_TILE_SIZE + x] = {rgb.r, rgb.g, rgb.b, 255}
		}
	}
}

mesh_skin_tile_to_rgba :: proc(mesh: ^Mesh, skin_idx: int, kind: UV_Tile_Kind, buf: [][4]u8) {
	mesh_tile_to_rgba(mesh, int(mesh.skins[skin_idx].tiles[kind]), buf)
}
//
// Don't wrap the result of this proc, the graphics card will manage the
// repeating of the texture when fed the un-wrapped positions.
//
// The positions passed here should be the positions at rest so that the
// material texture doesn't slide over the mesh as it moves.
//
surface_texel :: proc(surf: Surface, position: Position3D) -> [2]f32 {
	//
	// A surface material is laid out along two axis s & t, in order to
	// map a point in space to a texel we scale through dot product (and
	// apply the offset of the surface).
	//
	s := linalg.dot(position, surf.s_axis) + surf.s_offset
	t := linalg.dot(position, surf.t_axis) + surf.t_offset
	//
	// We return the position of the texel in the material for the
	// position on the surface.
	//
	return {s, t}
}

mesh_face_surface_texels :: proc(mesh: ^Mesh, face: Triangle) -> (texels: [3][2]f32, ok: bool) {
	//
	// The GPU will want to know the texel positions that sit at the
	// three vertices in the triangle.
	//
	surf := mesh_face_surface(mesh, face)

	if surf == nil do return {}, false

	for vert_idx, corner_idx in face.verts {
		texels[corner_idx] = surface_texel(surf^, mesh.verts[vert_idx].position)
	}

	return texels, true
}

mesh_tint_on_surface_face :: proc(
	mesh: ^Mesh,
	face: Triangle,
	barycentric_coordinates: [3]f32,
	material: ^Mesh,
	material_skin_idx: int,
) -> (
	tint: int,
	ok: bool,
) {
	//
	// Which tint of the material file is at any point of a given face
	// with a surface material?
	//
	texels := mesh_face_surface_texels(mesh, face) or_return

	st: [2]f32
	for texel, corner_idx in texels do st += texel * barycentric_coordinates[corner_idx]
	//
	// We wrap the calculated position around the tile so that the
	// material repeast across the surface.
	//
	x := int(math.floor(st.x)) %% UV_TILE_SIZE
	y := int(math.floor(st.y)) %% UV_TILE_SIZE

	return mesh_tint_at_texel(material, material_skin_idx, x, y), true
}
