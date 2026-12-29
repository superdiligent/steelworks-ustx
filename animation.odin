package ustx

import "core:math"
import "core:math/linalg"

MESH_MAX_BONES :: 32 // stored as u8
MESH_MAX_ANIM_SEQUENCES :: 32
MESH_QUATERNION_TOLERANCE :: 0.001

//
// Bones are numbered in two ways, and mixing them up is an easy mistake:
//
// * A bone index (bone_idx) is a position in mesh.bones, from 0.
// * A bone slot is what the file stores wherever something follows a
//   bone: slot 0 is the mesh itself, and slot N is mesh.bones[N - 1].
//
// Poses and placements have one entry per slot, so they are one longer
// than mesh.bones and are indexed by slot directly.
//
Bone_Slot :: distinct u8

bone_slot :: proc(bone_idx: int) -> Bone_Slot {
	return Bone_Slot(bone_idx + 1)
}
//
// The bone in a slot, or nil for slot 0 (the mesh itself).
//
slot_bone :: proc(bones: []Bone, slot: Bone_Slot) -> ^Bone {
	if slot == 0 do return nil

	return &bones[slot - 1]
}

Bone :: struct #packed {
	title:      Mesh_Component_Title,
	parent:     Bone_Slot,
	head:       Position3D,
	tail:       Position3D,
	//
	// A continuous joint can rotate around unconstrained (e.g. a wheel)
	// whereas a revoluate joint has a limited range (a set of
	// constraints) which is more typical in anatomy (e.g. you cannot
	// turn your upper arm all the way around).
	//
	// For a revolute joint we will keep the joint "on the rest pose
	// side" when blending animations that sit on opposite sides of
	// the axis we are turning around (the short turn would go through an
	// unnatural position).
	//
	continuous: b8,
}

Bone_Vertex_Binding :: struct #packed {
	bones: [2]Bone_Slot, // any vertex may be affected by up to 2 bones
	blend: u8, // how much of the blend is given to the second bone
}
//
// An animation wants to move and turn a bone in space, some distance and
// rotation, relative to the parent bone. Poses are the movements we
// blend between clips.
//
Bone_Pose :: struct {
	turn: quaternion128,
	move: Vector3D,
}
//
// After placement, here is the mesh-relative result for both the
// position and the turn / rotation. A placement will move the bound
// vertices in absolute space.
//
Bone_Placement :: struct {
	turn: quaternion128,
	head: Position3D,
}

place_bones :: proc(bones: []Bone, poses: []Bone_Pose, placements: []Bone_Placement) {
	placements[0] = {poses[0].turn, poses[0].move} // this is the mesh itself?

	for bone, bone_idx in bones {
		parent := placements[bone.parent]
		pose := poses[bone_slot(bone_idx)]

		offset: Vector3D

		if parent_bone := slot_bone(bones, bone.parent); parent_bone != nil {
			offset = bone.head - parent_bone.head
		} else {
			offset = bone.head
		}

		placements[bone_slot(bone_idx)] = {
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
	bone: Bone_Slot,
) -> Position3D {
	//
	// We have a vertex and we want to figure out where it should sit,
	// given some bones have moved in space (a join has had some
	// rotation).
	//
	bone_joint_position_at_rest: Position3D

	if bone_at_rest := slot_bone(bones, bone); bone_at_rest != nil {
		//
		// The bones list is offset by 1 to account for the case of no
		// bone being indicated by the value 0 when binding, which is
		// what slot_bone handles for us.
		//
		bone_joint_position_at_rest = bone_at_rest.head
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
		vertex_position_at_rest - bone_joint_position_at_rest,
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

place_vertex :: proc(bones: []Bone, placements: []Bone_Placement, vert: Vertex) -> Position3D {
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

mix_turns :: proc(a: [4]f32, b: [4]f32, ratio: f32, short_way: bool) -> [4]f32 {
	//
	// Shadow these names with local variables so we can mutate them
	// safely.
	//
	a, b := a, b

	if short_way {
		//
		// Any quaternion turn can be written as q or -q, doing a dot product
		// between a and b can tell us which direction is the short way.
		//
		// dot(a, b) >= 0 means b is the short way
		// dot(a, b) < 0 means -b is the short way i.e. we should invert b
		//
		if linalg.dot(a, b) < 0 do b = -b
	} else {
		//
		// Any turn with w below 0 can also be written as the negation,
		// i.e. -w to +w.
		//
		// By describing every turn as +w we keep all turns at most 180°
		// away from the rest pose at w = 1. If both turns are written
		// this way, the blended version will stay on the side (sign) of
		// the rest pose.
		//
		// When traveling from 170° to -170° we should go through 0° the
		// long way rather than through 180°.
		//
		if a.w < 0 do a = -a
		if b.w < 0 do b = -b
	}
	//
	// Imagine that we have some move we want to make along the surface
	// of a sphere for example, lerping linearly to some fractional ratio
	// will draw a straight line and leave the length of the vector less
	// than 1.
	//
	// We want that axis but we want to stretch it all the way back to the
	// surface of the sphere again so that the "bone is not compressed",
	// something like that... linalg.normalize uses the euclidean norm to
	// perform this stretch back to a length of 1.
	//
	return linalg.normalize(linalg.lerp(a, b, ratio))
}

blend_poses :: proc(bones: []Bone, a: []Bone_Pose, b: []Bone_Pose, ratio: f32, buf: []Bone_Pose) {
	share := clamp(ratio, 0, 1)

	for pose_idx in 0 ..< len(buf) {
		//
		// []Bone_Pose is indexed by bone slot: [0] is the mesh as a
		// whole, for which slot_bone gives us nil.
		//
		// Let's take the short way for the whole mesh (e.g. a large fan
		// or carousel turning as a whole, or animate a mesh which has no
		// actual bones) and then after that when looking at individual
		// bones, we must consider if the bone joint has continuous or
		// revolute range of movement.
		//
		// A continuous joint can always take the short way. A revolute
		// joint should move through the rest pose.
		//
		bone := slot_bone(bones, Bone_Slot(pose_idx))
		short_way := bone == nil || bool(bone.continuous)

		turn := mix_turns(
			transmute([4]f32)a[pose_idx].turn,
			transmute([4]f32)b[pose_idx].turn,
			share,
			short_way,
		)

		buf[pose_idx] = {
			turn = transmute(quaternion128)turn,
			move = linalg.lerp(a[pose_idx].move, b[pose_idx].move, share),
		}
	}
}

Animation_Sequence :: struct #packed {
	title:          Mesh_Component_Title,
	keyframe_count: u16,
	duration:       f32,
	loop:           b8,
}

Animation_Keyframe_Kind :: enum u8 {
	Turn,
	Move,
}
Animation_Keyframe :: struct #packed {
	bone: Bone_Slot, // 0 is the mesh itself
	time: f32,
	kind: Animation_Keyframe_Kind,
	vals: [4]f32, // quaternion if turn, position if move (last number is 0)
}

sequence_keyframes :: proc(mesh: ^Mesh, sequence_idx: int) -> []Animation_Keyframe {
	starts := 0
	length := mesh.anim_seqs[sequence_idx].keyframe_count

	for seq in mesh.anim_seqs[:sequence_idx] {
		starts += int(seq.keyframe_count)
	}

	return mesh.anim_keys[starts:][:length]
}
sequence_time :: proc(sequence: Animation_Sequence, time: f32) -> f32 {
	duration := sequence.duration

	if sequence.loop {
		return math.wrap(time, duration)
	} else {
		return clamp(time, 0, duration)
	}
}

Animation_Sequence_Channel_Iterator :: struct {
	frames: []Animation_Keyframe,
	at:     int,
}
//
// Each Animation_Sequence is laid out with its keyframes sorted by:
// 1. Bone
// 2. Kind (Bone + Kind = Channel)
// 3. Time
//
// This means the keyframes can be read linearly to pull an entire
// channel's worth of keyframes in one go.
//
same_channel :: proc(a: Animation_Keyframe, b: Animation_Keyframe) -> bool {
	//
	// We will assume you are comparing keyframes from the same sequence,
	// otherwise the result may be incorrect.
	//
	return a.bone == b.bone && a.kind == b.kind
}
next_channel :: proc(it: ^Animation_Sequence_Channel_Iterator) -> ([]Animation_Keyframe, bool) {
	if it.at >= len(it.frames) do return nil, false
	//
	// If the keyframes were not exhausted previously, let's start at
	// whatever index the iterator is currently at.
	//
	starts := it.at
	for it.at < len(it.frames) && same_channel(it.frames[starts], it.frames[it.at]) {
		it.at += 1
	}

	return it.frames[starts:it.at], true
}
//
// Tells us where a particular bone is at a particular time in an
// animation sequence.
//
sample_channel :: proc(
	channel: []Animation_Keyframe,
	sequence: Animation_Sequence,
	time: f32, // pass any time, we'll handle looping in here.
) -> [4]f32 {
	c_kind := channel[0].kind // the same across an entire channel
	s_time := sequence_time(sequence, time)

	last := channel[len(channel) - 1]
	prev: Animation_Keyframe
	next: Animation_Keyframe
	//
	// There are essentially two cases to handle separately and the first
	// one further depends on looping behaviour.
	//
	// 1. The normalised time requested falls on or after the last frame
	//    specified for the channel.
	//
	//    A. If the sequence is looped, `next` is the first frame of the
	//       channel (we wrap across back to the first frame).
	//
	//    B. If the sequence is clamped, `next` is the last frame of the
	//       channel (we freeze at the final frame)
	//
	// 2. The normalised time sits strictly before the time of the last
	//    frame specified for the channel.
	//
	//
	if s_time >= last.time {
		prev = last
		next = channel[0] if sequence.loop else prev
	} else {
		for frame in channel {
			if s_time >= frame.time {
				prev = frame
			}
			if s_time < frame.time {
				next = frame
				break
			}
		}
	}
	//
	// Now we have our "book-ends" let's establish the "gap" and figure
	// out how to interpolate appropriately!
	//
	next_time := next.time
	prev_time := prev.time
	span := next_time - prev_time

	if sequence.loop && span <= 0 {
		//
		// If this was a wrapped loop (s_time after last frame) then we
		// have a negative value because next time is 0 and prev time is
		// some larger value approaching sequence.duration.
		//
		// By adding sequence.duration back on we get the distance when
		// wrapping.
		//
		span += sequence.duration
	}
	//
	// In order to work out what proportion of the interpolated pose
	// should come from prev and next respectively, we look at the ratio
	// of distance between prev and next where s_time sits.
	//
	ratio := (s_time - prev_time) / span if span > 0 else 0
	//
	// Time to interpolate (Let's BERRY BLENDER!)
	//
	a := prev.vals
	b := next.vals

	if c_kind == .Move {
		//
		// A "move" is a simple interpolation, the positions are shifted
		// in a straight line through space from a to b.
		//
		return linalg.lerp(a, b, ratio)
	}

	return mix_turns(a, b, ratio, short_way = true)
}
//
// When sampling the sequence we will accept a reusable area of memory for
// poses so that we don't have to re-allocate and de-allocate on every
// call.
//
sample_sequence :: proc(mesh: ^Mesh, sequence_idx: int, time: f32, buf: []Bone_Pose) {
	//
	// We will reset every pose in the buffer to an empty quaternion turn
	// and no move.
	//
	for &pose in buf {
		pose = {
			//
			// QUATERNIONF32_IDENTITY: quaternion128 : Quaternionf32(1)
			// {0, 0, 0, 1} is an empty turn
			//
			turn = linalg.QUATERNIONF32_IDENTITY,
			move = {0, 0, 0},
		}
	}
	//
	//
	//
	sequence := mesh.anim_seqs[sequence_idx]
	channels := Animation_Sequence_Channel_Iterator {
		frames = sequence_keyframes(mesh, sequence_idx),
	}

	for channel in next_channel(&channels) {
		c_kind := channel[0].kind
		c_bone := channel[0].bone

		value := sample_channel(channel, sequence, time)

		switch c_kind {
		case .Turn:
			buf[c_bone].turn = quaternion(x = value.x, y = value.y, z = value.z, w = value.w)
		case .Move:
			buf[c_bone].move = value.xyz
		}
	}
}

Animation_Event :: struct #packed {
	title:    Mesh_Component_Title,
	sequence: u8,
	time:     f32,
}

sequence_events :: proc(mesh: ^Mesh, sequence_idx: int) -> []Animation_Event {
	first := 0
	//
	// Animation events are laid out in the order of the sequences.
	//
	for first < len(mesh.anim_evts) && int(mesh.anim_evts[first].sequence) < sequence_idx {
		first += 1
	}

	until := first
	for until < len(mesh.anim_evts) && int(mesh.anim_evts[until].sequence) == sequence_idx {
		until += 1
	}

	return mesh.anim_evts[first:until]
}

event_count_between :: proc(
	sequence: Animation_Sequence,
	event: Animation_Event,
	from: f32,
	to: f32,
) -> int {
	time := event.time
	duration := sequence.duration

	if !sequence.loop {
		return 1 if from <= time && time < to else 0
	}

	num_to := math.ceil((to - time) / duration)
	num_from := math.ceil((from - time) / duration)

	return int(num_to - num_from)
}
