package ustx

import "core:math/linalg"

MESH_MAX_BONES :: 32 // stored as u8

Node :: struct {
	// Any Node can be animated (has a channel)
}
Root :: struct {
	// The root is a Node (allows us to animate movement in space in some cases)
}

Bone :: struct #packed {
	title:  Mesh_Component_Title,
	parent: u8,
	head:   Position3D,
	tail:   Position3D,
	// spins: b8, // for wheels? not sure we need this right now / yet
}

Bone_Vertex_Binding :: struct #packed {
	bones: [2]u8, // any vertex may be affected by up to 2 bones
	blend: u8, // how much of the blend is given to the second bone
}
//
// An animation wants to move and turn a bone in space, some distance and
// rotation, relative to the parent bone. Poses are the movements we
// blend between clips.
//
Bone_Pose :: struct {
	turn: quaternion128,
	move: [3]f32,
}
//
// After placement, here is the mesh-relative result for both the
// position and the turn / rotation. A placement will move the bound
// vertices in absolute space.
//
Bone_Placement :: struct {
	turn: quaternion128,
	head: [3]f32,
}

place_bones :: proc(bones: []Bone, poses: []Bone_Pose, placements: []Bone_Placement) {
	placements[0] = {poses[0].turn, poses[0].move} // this is the mesh itself?

	for bone, i in bones {
		parent := placements[bone.parent]
		pose := poses[i + 1]

		offset: [3]f32

		if bone.parent > 0 {
			offset = ([3]f32)(bone.head - bones[bone.parent - 1].head)
		} else {
			offset = ([3]f32)(bone.head)
		}

		placements[i + 1] = {
			//
			// Each placement considers the parent bone placement which
			// must have come before it as a result of strict ordering,
			// and applying its own pose turn from there.
			//
			turn = parent.turn * pose.turn,
			head = parent.head + linalg.mul(parent.turn, offset + pose.move),
		}
	}
}

follow_bone_placement :: proc(
	bones: []Bone,
	placements: []Bone_Placement,
	vertex_position_at_rest: Position3D,
	bone: u8,
) -> [3]f32 {
	//
	// We have a vertex and we want to figure out where it should sit,
	// given some bones have moved in space (a join has had some
	// rotation).
	//
	bone_joint_position_at_rest: Position3D

	if bone > 0 {
		//
		// The bones list is offset by 1 to account for the case of no
		// bone being indicated by the value 0 when binding.
		//
		bone_joint_position_at_rest = bones[bone - 1].head
	} else {
		//
		// This is implicit already but lets be explicit so I can
		// remember what this is doing later!
		//
		bone_joint_position_at_rest = {0, 0, 0}
	}
	//
	// First, the turn we want to apply onto the vertex, which since it
	// comes from a placement, means it considers the turns of all
	// prior bones in the hierarchy.
	//
	vertex_offset_after_rotation := linalg.mul(
		placements[bone].turn,
		//
		// Then, the offset between the joint and the vertex at rest.
		// 
		([3]f32)(vertex_position_at_rest - bone_joint_position_at_rest),
	)
	//
	// Finally, we have the vertex placement after the rotation of the
	// joint has been applied, at least the one this bone would like.
	//
	// If the vertex is bound to multiple bones, each one supplies a
	// value like this, and then we lerp.
	//
	// The joint placement + the vertex offset from the joint after
	// rotation.
	//
	return placements[bone].head + vertex_offset_after_rotation
}

place_vertex :: proc(bones: []Bone, placements: []Bone_Placement, vert: Vertex) -> [3]f32 {
	//
	// A vertex considers two bones at most, let's find out where they'd
	// each like the vertex to sit!
	//
	a := follow_bone_placement(bones, placements, vert.position, vert.binding.bones[0])
	b := follow_bone_placement(bones, placements, vert.position, vert.binding.bones[1])
	//
	// Now let's blend according to the binding setting.
	//
	return linalg.lerp(a, b, f32(vert.binding.blend) / 255)
}
