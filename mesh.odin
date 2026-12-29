package ustx

import "base:runtime"
import "core:math"
import "core:math/linalg"
import "core:strings"

Mesh_Error :: enum {
	None,
	Unsupported_Variant,
	Unsupported_Tile_Kind,
	Unsupported_Tile_Count,
	Unsupported_Skin_Count,
	Unsupported_Surf_Count,
	Unsupported_Vert_Count,
	Unsupported_Face_Count,
	Unsupported_Bone_Count,
	Unsupported_Sock_Count,
	Unsupported_Anim_Sequence_Count,
	Invalid_Kind_Palette_Index,
	Invalid_Tile_Reference,
	Invalid_Skin_Title,
	Invalid_Surf,
	Invalid_Surf_Reference,
	Invalid_Face_Reference,
	Invalid_Face,
	Invalid_Vert_Position,
	Invalid_Vert_Bone_Binding,
	Invalid_Bone_Title,
	Invalid_Bone_Sequence,
	Invalid_Bone_Position,
	Invalid_Bone_Turn_Mode,
	Invalid_Sock_Title,
	Invalid_Sock_Bone,
	Invalid_Sock_Position,
	Invalid_Sock_Turn,
	Invalid_UV_Coordinate,
	Invalid_Anim_Sequence_Title,
	Invalid_Anim_Sequence,
	Invalid_Anim_Sequence_Reference,
	Invalid_Anim_Keyframe,
	Invalid_Anim_Event_Title,
	Invalid_Anim_Event,
}

Mesh :: struct {
	variant:   USTX_Variant,
	//
	// By using a slice we avoid putting image data on the stack when
	// creating a mesh.
	//
	tiles:     []UV_Tile,
	kinds:     []UV_Tile_Kind,
	skins:     []Skin,
	tints:     [TINTS_COUNT][3]u8,
	surfs:     []Surface,
	verts:     []Vertex,
	faces:     []Triangle,
	bones:     []Bone,
	socks:     []Socket,
	anim_seqs: []Animation_Sequence,
	anim_keys: []Animation_Keyframe,
	anim_evts: []Animation_Event,
}
//
// Limitations for mesh variants, in order to be able to appropriately
// and flexibly validate them.
//
// [0] -> Minimum number of triangles
// [1] -> Maximum number of triangles
//
@(rodata)
MESH_VARIANT_LIMITS := [USTX_Variant][2]int {
	//
	// As a result of these limits, a new mesh needs to be instantiated
	// with some basic geometry, i.e.
	// * Object: 1 triangle, centered at ORIGIN_3D, z=0
	// * Environment: 2 triangles (square), centered at ORIGIN_3D, z=0
	// * Material: no geometry
	//
	// TBD: We *could* consider treating material files as a 2d mesh with
	// multiple skins (tiling textures).
	//
	.Object      = {1, 1024},
	.Environment = {2, 16384}, // must be square, can't be less than 2 triangles
	.Material    = {2, 2}, // we'll configure textures with a single square for rendering
}
//
// Maximum distance from origin, i.e. ±N meters in x, y or z
//
MESH_MAX_EXTENT :: 128


mesh_validate :: proc(mesh: ^Mesh) -> Mesh_Error {
	if int(mesh.variant) >= len(USTX_Variant) do return .Unsupported_Variant
	if len(mesh.kinds) != len(mesh.tiles) do return .Unsupported_Tile_Count
	if len(mesh.tiles) < MESH_MIN_UV_TILES do return .Unsupported_Tile_Count
	if len(mesh.tiles) > MESH_MAX_UV_TILES do return .Unsupported_Tile_Count
	if len(mesh.skins) < 1 do return .Unsupported_Skin_Count
	if len(mesh.skins) > 255 do return .Unsupported_Skin_Count
	if len(mesh.surfs) > MESH_MAX_SURFACES do return .Unsupported_Surf_Count
	if len(mesh.surfs) < 1 && mesh.variant == .Environment do return .Unsupported_Surf_Count
	if len(mesh.surfs) > 0 && mesh.variant == .Material do return .Unsupported_Surf_Count
	if len(mesh.faces) > MESH_VARIANT_LIMITS[mesh.variant][1] do return .Unsupported_Face_Count
	if len(mesh.faces) < MESH_VARIANT_LIMITS[mesh.variant][0] do return .Unsupported_Face_Count
	if len(mesh.verts) > len(mesh.faces) * 3 do return .Unsupported_Vert_Count
	if len(mesh.verts) < min(1, MESH_VARIANT_LIMITS[mesh.variant][0]) * 3 do return .Unsupported_Vert_Count
	if len(mesh.bones) > MESH_MAX_BONES do return .Unsupported_Bone_Count
	if len(mesh.bones) > 0 && mesh.variant != .Object do return .Unsupported_Bone_Count
	if len(mesh.socks) > MESH_MAX_SOCKETS do return .Unsupported_Sock_Count
	if len(mesh.socks) > 0 && mesh.variant != .Object do return .Unsupported_Sock_Count
	if len(mesh.anim_seqs) > 0 && mesh.variant != .Object do return .Unsupported_Anim_Sequence_Count
	if len(mesh.anim_seqs) > MESH_MAX_ANIM_SEQUENCES do return .Unsupported_Anim_Sequence_Count

	for kind, tile_idx in mesh.kinds {
		if int(kind) >= MESH_NUM_UV_TILE_KINDS do return .Unsupported_Tile_Kind

		plte_min_idx := UV_TILE_KIND_PALETTE_INDICES[kind][0]
		plte_max_idx := UV_TILE_KIND_PALETTE_INDICES[kind][1]

		for &row in mesh.tiles[tile_idx] {
			for plte_idx in row {
				if int(plte_idx) < plte_min_idx do return .Invalid_Kind_Palette_Index
				if int(plte_idx) >= plte_max_idx do return .Invalid_Kind_Palette_Index
			}
		}
	}

	for &skin in mesh.skins {
		if !mesh_component_title_is_valid(&skin.title) do return .Invalid_Skin_Title

		for tile_idx, kind in skin.tiles {
			if int(tile_idx) >= len(mesh.tiles) do return .Invalid_Tile_Reference
			if mesh.kinds[tile_idx] != kind do return .Invalid_Tile_Reference
		}
	}

	for surf in mesh.surfs {
		if !mesh_surface_is_valid(surf) do return .Invalid_Surf
	}


	for vert in mesh.verts {
		for pos in vert.position {
			if math.is_nan(pos) do return .Invalid_Vert_Position
			if math.is_inf(pos) do return .Invalid_Vert_Position
			if abs(pos) > MESH_MAX_EXTENT do return .Invalid_Vert_Position
		}

		for bone in vert.binding.bones {
			if int(bone) > len(mesh.bones) do return .Invalid_Vert_Bone_Binding
		}
		//
		// We should only have "no blending" if there is 0 or 1 bones
		// bound to the vertex, and if we have some blend, we must
		// specify two different bones in the binding.
		//
		if vert.binding.blend == 0 && vert.binding.bones[1] != 0 do return .Invalid_Vert_Bone_Binding
		if vert.binding.blend != 0 && vert.binding.bones[0] == vert.binding.bones[1] do return .Invalid_Vert_Bone_Binding
	}

	for face in mesh.faces {
		for vert_idx, corner_idx in face.verts {
			if vert_idx == face.verts[(corner_idx + 1) % 3] do return .Invalid_Face
			if int(vert_idx) >= len(mesh.verts) do return .Invalid_Face_Reference
		}
		for uv in face.uvs {
			if uv[0] > UV_TILE_SIZE do return .Invalid_UV_Coordinate
			if uv[1] > UV_TILE_SIZE do return .Invalid_UV_Coordinate
		}

		if int(face.surface) == 0 && mesh.variant == .Environment do return .Invalid_Surf_Reference
		if int(face.surface) > len(mesh.surfs) do return .Invalid_Surf_Reference
	}

	for &bone, bone_idx in mesh.bones {
		if !mesh_component_title_is_valid(&bone.title) do return .Invalid_Bone_Title
		//
		// Must be laid out in order (parent -> child) but relationship
		// is defined in the inverse so that we can have one parent,
		// multiple children.
		//
		if int(bone.parent) > bone_idx do return .Invalid_Bone_Sequence
		if transmute(u8)bone.continuous > 1 do return .Invalid_Bone_Turn_Mode

		for pos in bone.head {
			if math.is_nan(pos) do return .Invalid_Bone_Position
			if math.is_inf(pos) do return .Invalid_Bone_Position
			if abs(pos) > MESH_MAX_EXTENT do return .Invalid_Bone_Position
		}
		for pos in bone.tail {
			if math.is_nan(pos) do return .Invalid_Bone_Position
			if math.is_inf(pos) do return .Invalid_Bone_Position
			if abs(pos) > MESH_MAX_EXTENT do return .Invalid_Bone_Position
		}
		for &earlier in mesh.bones[:bone_idx] {
			if earlier.title == bone.title do return .Invalid_Bone_Title
		}
	}

	for &socket, sock_idx in mesh.socks {
		if !mesh_component_title_is_valid(&socket.title) do return .Invalid_Sock_Title

		if int(socket.bone) > len(mesh.bones) do return .Invalid_Sock_Bone

		for pos in socket.position {
			if math.is_nan(pos) do return .Invalid_Sock_Position
			if math.is_inf(pos) do return .Invalid_Sock_Position
			if abs(pos) > MESH_MAX_EXTENT do return .Invalid_Sock_Position
		}

		quaternion_magnitude := linalg.length(socket.turn)
		if math.is_nan(quaternion_magnitude) do return .Invalid_Sock_Turn
		if abs(quaternion_magnitude - 1) > MESH_QUATERNION_TOLERANCE do return .Invalid_Sock_Turn

		for &earlier in mesh.socks[:sock_idx] {
			if earlier.title == socket.title do return .Invalid_Sock_Title
		}
	}

	//
	// The iterator is based on the sequence frame count so by checking
	// the frames we actually validated we will know that what the header
	// declared matches what the sequence declared, and that each
	// sequence contained that many valid keyframes in practice.
	//
	frames_validated := 0

	for &sequence, sequence_idx in mesh.anim_seqs {
		if !mesh_component_title_is_valid(&sequence.title) do return .Invalid_Anim_Sequence_Title
		if sequence.duration <= 0 do return .Invalid_Anim_Sequence
		if math.is_nan(sequence.duration) do return .Invalid_Anim_Sequence
		if math.is_inf(sequence.duration) do return .Invalid_Anim_Sequence
		if transmute(u8)sequence.loop > 1 do return .Invalid_Anim_Sequence
		if sequence.keyframe_count < 1 do return .Invalid_Anim_Sequence
		if frames_validated + int(sequence.keyframe_count) > len(mesh.anim_keys) do return .Invalid_Anim_Keyframe

		channels := Animation_Sequence_Channel_Iterator {
			frames = sequence_keyframes(mesh, sequence_idx),
		}

		for channel in next_channel(&channels) {
			//
			// We know from the iterator that bone and kind are the same
			// across all frames in the channel.
			//
			first := channel[0]

			if first.time != 0 do return .Invalid_Anim_Keyframe
			if int(first.bone) > len(mesh.bones) do return .Invalid_Anim_Keyframe
			if int(first.kind) >= len(Animation_Keyframe_Kind) do return .Invalid_Anim_Keyframe

			for frame in channel {
				if math.is_nan(frame.time) do return .Invalid_Anim_Keyframe
				if math.is_inf(frame.time) do return .Invalid_Anim_Keyframe
				if frame.time < 0 do return .Invalid_Anim_Keyframe
				if frame.time > sequence.duration do return .Invalid_Anim_Keyframe

				switch frame.kind {
				case .Turn:
					//
					// Euler's Rotation Theorem & Quaternions
					// --------------------------------------------------
					// Any combination of rotations around the axes x, y
					// and z can also be considered as a single rotation
					// around *one* diagonal axis.
					//
					// So, consider a point in space at x, y, z and draw
					// a line to origin and you now have a single axis we
					// can rotate around with one rotation.
					//
					// As with rotations around x, y & z, the rotation is
					// like a circular arrow counter clockwise around that
					// axis.
					//
					// You can think of this vector as pointing to any
					// place in a sphere that sits around origin, with a
					// radius of 1 (max length of vector).
					//
					// The length of the vector represents how far around
					// this axis we are rotating up to one half turn.
					//
					// One half turn is 180deg (or 1π rad) for which
					// linalg.length(xyz) is 1. Note that we said xyz,
					// not xyzw.
					//
					// The sign of the remaining term w essentially tells
					// us which side of deg(0) the xyz angle sits, thus
					// allowing us to represent a full turn with a half
					// turn angle and a sign.
					//
					// When you treat w as a fourth dimension, the abs
					// distance from origin should equal 1, i.e. the
					// abs value of w is in relation to xyz, and the sign
					// tells us (in the context of multiple quaternions
					// across keyframes) which direction to travel as we
					// blend.
					//
					quaternion_magnitude := linalg.length(frame.vals)
					if math.is_nan(quaternion_magnitude) do return .Invalid_Anim_Keyframe
					if abs(quaternion_magnitude - 1) > MESH_QUATERNION_TOLERANCE do return .Invalid_Anim_Keyframe
				case .Move:
					//
					// Odin has default accessors for small arrays
					// for specifically position and colorspaces,
					// e.g. [4]f32 -> x,y,z,w
					//
					for pos in frame.vals.xyz {
						if abs(pos) > MESH_MAX_EXTENT do return .Invalid_Anim_Keyframe
					}
					if frame.vals.w != 0 do return .Invalid_Anim_Keyframe
				}

				frames_validated += 1
			}
		}
	}

	if frames_validated != len(mesh.anim_keys) do return .Invalid_Anim_Keyframe

	for &event, event_idx in mesh.anim_evts {
		if !mesh_component_title_is_valid(&event.title) do return .Invalid_Anim_Event_Title
		if int(event.sequence) >= len(mesh.anim_seqs) do return .Invalid_Anim_Sequence_Reference

		sequence := mesh.anim_seqs[event.sequence]

		if math.is_nan(event.time) do return .Invalid_Anim_Event
		if event.time < 0 do return .Invalid_Anim_Event
		if event.time > sequence.duration do return .Invalid_Anim_Event
		if sequence.loop && event.time == sequence.duration do return .Invalid_Anim_Event

		if event_idx > 0 {
			previous := mesh.anim_evts[event_idx - 1]
			//
			// We do not require uniqueness in event titles because a
			// walk loop would contain two footstep events.
			//
			if previous.sequence > event.sequence do return .Invalid_Anim_Event
			if previous.sequence == event.sequence && previous.time > event.time do return .Invalid_Anim_Event
		}
	}

	return nil
}


mesh_allocate :: proc(
	variant: u8,
	tiles_count: u8,
	skins_count: u8,
	surfs_count: u8,
	verts_count: u16,
	faces_count: u16,
	bones_count: u8,
	socks_count: u8,
	anim_seqs_count: u8,
	anim_keys_count: u16,
	anim_evts_count: u16,
	allocator := context.allocator,
) -> (
	mesh: Mesh,
	err: runtime.Allocator_Error,
) {
	defer if err != nil {
		mesh_destroy(&mesh, allocator)
		mesh = {}
	}
	//
	// We don't `make` inline because it would lead to mesh_destroy not
	// being able to delete the property which failed, since the first make
	// would have allocated memory but that memory would not have yet been
	// given the reference to memory until the second one "succeeds"
	// (and if it fails this memory is leaked).
	//
	mesh = Mesh {
		variant = USTX_Variant(variant), // validated later
	}
	mesh.tiles = make([]UV_Tile, tiles_count, allocator) or_return
	mesh.kinds = make([]UV_Tile_Kind, tiles_count, allocator) or_return
	mesh.skins = make([]Skin, skins_count, allocator) or_return
	mesh.surfs = make([]Surface, surfs_count, allocator) or_return
	mesh.verts = make([]Vertex, verts_count, allocator) or_return
	mesh.faces = make([]Triangle, faces_count, allocator) or_return
	mesh.bones = make([]Bone, bones_count, allocator) or_return
	mesh.socks = make([]Socket, socks_count, allocator) or_return
	mesh.anim_seqs = make([]Animation_Sequence, anim_seqs_count, allocator) or_return
	mesh.anim_keys = make([]Animation_Keyframe, anim_keys_count, allocator) or_return
	mesh.anim_evts = make([]Animation_Event, anim_evts_count, allocator) or_return

	return mesh, nil
}

mesh_destroy :: proc(mesh: ^Mesh, allocator := context.allocator) {
	delete(mesh.tiles, allocator)
	delete(mesh.kinds, allocator)
	delete(mesh.skins, allocator)
	delete(mesh.surfs, allocator)
	delete(mesh.verts, allocator)
	delete(mesh.faces, allocator)
	delete(mesh.bones, allocator)
	delete(mesh.socks, allocator)
	delete(mesh.anim_seqs, allocator)
	delete(mesh.anim_keys, allocator)
	delete(mesh.anim_evts, allocator)
}

mesh_skin_uv_tile_of_kind :: proc(mesh: ^Mesh, skin_idx: int, kind: UV_Tile_Kind) -> ^UV_Tile {
	return &mesh.tiles[mesh.skins[skin_idx].tiles[kind]]
}
//
// We index the surfaces from 1 in order to allow "0" to mean a triangle
// does not map to any surface.
//
mesh_face_surface :: proc(mesh: ^Mesh, face: Triangle) -> ^Surface {
	if face.surface == 0 do return nil

	return &mesh.surfs[face.surface - 1]
}

MESH_COMPONENT_TITLE_LENGTH :: 24
Mesh_Component_Title :: [MESH_COMPONENT_TITLE_LENGTH]u8

mesh_component_title_from_string :: proc(str: string) -> (title: Mesh_Component_Title, ok: bool) {
	if len(str) == 0 || len(str) > MESH_COMPONENT_TITLE_LENGTH {
		return {}, false
	}

	for r in str {
		if !mesh_component_title_character_is_valid(r) {
			return {}, false
		}
	}

	copy(title[:], str)

	return title, true
}

mesh_component_title_to_string :: proc(title: ^Mesh_Component_Title) -> string {
	return strings.truncate_to_byte(string(title[:]), 0)
}

mesh_component_title_is_valid :: proc(title: ^Mesh_Component_Title) -> bool {
	str := strings.truncate_to_byte(string(title[:]), 0)

	if len(str) == 0 || len(str) > MESH_COMPONENT_TITLE_LENGTH {
		return false
	}

	for r in str {
		if !mesh_component_title_character_is_valid(r) {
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
mesh_component_title_character_is_valid :: proc(r: rune) -> bool {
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
