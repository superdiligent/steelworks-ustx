package ustx

MESH_MAX_SOCKETS :: 16
//
// A socket is a point on a character or object where we can attach or
// place something which relates to it rigidly. For instance, a character
// can hold an item.
//
// A socket requires 3 components:
//
// 1. A position in space, which is *not* one particular vertex in the
//    mesh, such that it is not geometry that gets edited or removed.
//
// 2. A quaternion which gives us an axis in space (a direction to point
//    the object which is attached to the socket), and also a rotation,
//    meaning we can decide to aim the sharp side of an axe outward away
//    from the character by knowing how to attach it to the sockets
//    quaternion. It essentially gives objects an axis along which they
//    have a "front and back, left and right".
//
// 3. A single bone binding so that it can move, but only rigidly. It
//    should never be blended between bones. Any attached thing should be
//    rigid at the point of attachment, e.g. a "grip" or similar.
//
Socket :: struct #packed {
	title:    Mesh_Component_Title,
	bone:     u8,
	position: Position3D,
	turn:     [4]f32le,
}

place_socket :: proc(
	bones: []Bone,
	placements: []Bone_Placement,
	socket: Socket,
) -> Bone_Placement {
	turn := quaternion(
		x = f32(socket.turn.x),
		y = f32(socket.turn.y),
		z = f32(socket.turn.z),
		w = f32(socket.turn.w),
	)
	//
	// In order to place a socket we reuse the code for placing bones and
	// vertices. The rotational aspect borrows from bones, whereas the
	// positional aspect is exactly the same as placign a vertex with
	// only one bound bone.
	//
	return {
		turn = placements[socket.bone].turn * turn,
		head = follow_bone_placement(bones, placements, socket.position, socket.bone),
	}
}
