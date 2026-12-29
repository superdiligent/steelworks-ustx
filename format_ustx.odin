package ustx

import "core:slice"

USTX_VERSION :: 1
//
// Every number in the file is little-endian, and the structs below and
// in the rest of the package are copied to and from the file as they
// are. That only works on a little-endian machine, which is every
// machine we build for. If that ever changes, this is the place to swap
// bytes on the way in and out.
//
#assert(ODIN_ENDIAN == .Little)
USTX_Header :: struct #packed {
	version:         u16,
	variant:         u8, // kind of ustx file: Object, Environment, Material
	tiles_count:     u8,
	skins_count:     u8,
	surfs_count:     u8,
	verts_count:     u16,
	faces_count:     u16,
	bones_count:     u8,
	socks_count:     u8,
	anim_seqs_count: u8,
	anim_keys_count: u16,
	anim_evts_count: u16,
}
USTX_Section_Name :: [5]u8
USTX_Section_Header :: struct #packed {
	name: USTX_Section_Name,
	size: u32,
}
USTX_Variant :: enum u8 {
	Object,
	Environment,
	Material,
}

Section_Index :: enum u8 {
	// TILES, // these are in the IDAT chunk
	KINDS,
	SKINS,
	// TINTS, // these are in the PLTE chunk
	SURFS,
	VERTS,
	FACES,
	BONES,
	SOCKS,
	ASEQS,
	AKEYS,
	AEVTS,
}
@(rodata)
SECTION_NAMES := [Section_Index]USTX_Section_Name {
	// .TILES = "TILES", // these are in the IDAT chunk
	.KINDS = "KINDS",
	.SKINS = "SKINS",
	// .TINTS = "TINTS", // these are in the PLTE chunk
	.SURFS = "SURFS",
	.VERTS = "VERTS",
	.FACES = "FACES",
	.BONES = "BONES",
	.SOCKS = "SOCKS",
	.ASEQS = "ASEQS",
	.AKEYS = "AKEYS",
	.AEVTS = "AEVTS",
}

@(private)
ustx_chunk_to_mesh :: proc(
	chunk: []byte,
	allocator := context.allocator,
) -> (
	mesh: Mesh,
	err: Error,
) {
	defer if err != nil {
		mesh_destroy(&mesh, allocator)
		mesh = {}
	}

	if len(chunk) < size_of(USTX_Header) do return {}, .Invalid_Chunk

	header := (^USTX_Header)(raw_data(chunk))^
	if header.version != USTX_VERSION do return {}, .Unsupported_Version
	if int(header.variant) >= len(USTX_Variant) do return {}, .Unsupported_Variant
	if header.tiles_count > MESH_MAX_UV_TILES do return {}, .Unsupported_Tile_Count
	if header.tiles_count < MESH_MIN_UV_TILES do return {}, .Unsupported_Tile_Count

	mesh = mesh_allocate(
		header.variant,
		header.tiles_count,
		header.skins_count,
		header.surfs_count,
		header.verts_count,
		header.faces_count,
		header.bones_count,
		header.socks_count,
		header.anim_seqs_count,
		header.anim_keys_count,
		header.anim_evts_count,
		allocator,
	) or_return
	rest := chunk[size_of(USTX_Header):]

	for name_expected, section_idx in SECTION_NAMES {
		//
		// Note that within the failure cases of this loop we still return
		// mesh, err rather than {}, err because we want our defer to receive
		// the allocated mesh data (if any), not some empty husk of a mesh.
		//
		name_actual, content := consume_section(&rest) or_return

		if name_actual != name_expected do return mesh, .Invalid_Section_Order

		target: []byte

		switch section_idx {
		case .KINDS:
			target = slice.to_bytes(mesh.kinds)
		case .SKINS:
			target = slice.to_bytes(mesh.skins)
		case .SURFS:
			target = slice.to_bytes(mesh.surfs)
		case .VERTS:
			target = slice.to_bytes(mesh.verts)
		case .FACES:
			target = slice.to_bytes(mesh.faces)
		case .BONES:
			target = slice.to_bytes(mesh.bones)
		case .SOCKS:
			target = slice.to_bytes(mesh.socks)
		case .ASEQS:
			target = slice.to_bytes(mesh.anim_seqs)
		case .AKEYS:
			target = slice.to_bytes(mesh.anim_keys)
		case .AEVTS:
			target = slice.to_bytes(mesh.anim_evts)
		}

		if len(content) != len(target) do return mesh, .Invalid_Section

		copy(target, content)
	}

	if len(rest) != 0 do return mesh, .Invalid_Section

	return mesh, nil
}

@(private)
mesh_to_ustx_chunk :: proc(
	mesh: ^Mesh,
	allocator := context.allocator,
) -> (
	ustx: []byte,
	err: Error,
) {
	header := transmute([size_of(USTX_Header)]byte)USTX_Header {
		version = USTX_VERSION,
		variant = u8(mesh.variant),
		tiles_count = u8(len(mesh.tiles)),
		skins_count = u8(len(mesh.skins)),
		surfs_count = u8(len(mesh.surfs)),
		verts_count = u16(len(mesh.verts)),
		faces_count = u16(len(mesh.faces)),
		bones_count = u8(len(mesh.bones)),
		socks_count = u8(len(mesh.socks)),
		anim_seqs_count = u8(len(mesh.anim_seqs)),
		anim_keys_count = u16(len(mesh.anim_keys)),
		anim_evts_count = u16(len(mesh.anim_evts)),
	}

	kinds := slice.to_bytes(mesh.kinds)
	skins := slice.to_bytes(mesh.skins)
	surfs := slice.to_bytes(mesh.surfs)
	verts := slice.to_bytes(mesh.verts)
	faces := slice.to_bytes(mesh.faces)
	bones := slice.to_bytes(mesh.bones)
	socks := slice.to_bytes(mesh.socks)
	aseqs := slice.to_bytes(mesh.anim_seqs)
	akeys := slice.to_bytes(mesh.anim_keys)
	aevts := slice.to_bytes(mesh.anim_evts)
	kinds_section_size := size_of(USTX_Section_Header) + len(kinds)
	skins_section_size := size_of(USTX_Section_Header) + len(skins)
	surfs_section_size := size_of(USTX_Section_Header) + len(surfs)
	verts_section_size := size_of(USTX_Section_Header) + len(verts)
	faces_section_size := size_of(USTX_Section_Header) + len(faces)
	bones_section_size := size_of(USTX_Section_Header) + len(bones)
	socks_section_size := size_of(USTX_Section_Header) + len(socks)
	aseqs_section_size := size_of(USTX_Section_Header) + len(aseqs)
	akeys_section_size := size_of(USTX_Section_Header) + len(akeys)
	aevts_section_size := size_of(USTX_Section_Header) + len(aevts)
	total_size :=
		size_of(USTX_Header) +
		kinds_section_size +
		skins_section_size +
		surfs_section_size +
		verts_section_size +
		faces_section_size +
		bones_section_size +
		socks_section_size +
		aseqs_section_size +
		akeys_section_size +
		aevts_section_size

	out := make([dynamic]byte, 0, total_size, allocator) or_return

	append(&out, ..header[:])
	append_ustx_section(&out, .KINDS, kinds)
	append_ustx_section(&out, .SKINS, skins)
	append_ustx_section(&out, .SURFS, surfs)
	append_ustx_section(&out, .VERTS, verts)
	append_ustx_section(&out, .FACES, faces)
	append_ustx_section(&out, .BONES, bones)
	append_ustx_section(&out, .SOCKS, socks)
	append_ustx_section(&out, .ASEQS, aseqs)
	append_ustx_section(&out, .AKEYS, akeys)
	append_ustx_section(&out, .AEVTS, aevts)

	return out[:], nil
}

@(private)
append_ustx_section :: proc(
	out: ^[dynamic]byte,
	section_idx: Section_Index,
	section_content: []byte,
) {
	section_header := transmute([size_of(USTX_Section_Header)]byte)USTX_Section_Header {
		name = SECTION_NAMES[section_idx],
		size = u32(len(section_content)),
	}

	append(out, ..section_header[:])
	append(out, ..section_content)
}

@(private)
consume_section :: proc(rest: ^[]byte) -> (USTX_Section_Name, []byte, USTX_Error) {
	r := rest^

	if len(r) < size_of(USTX_Section_Header) do return {}, {}, .Invalid_Section

	section_header := (^USTX_Section_Header)(raw_data(r))^
	section_size := int(section_header.size)
	rest_after_header := r[size_of(USTX_Section_Header):]

	if int(section_size) > len(rest_after_header) do return {}, {}, .Invalid_Section

	rest^ = rest_after_header[section_size:]

	return section_header.name, rest_after_header[:section_size], nil
}
