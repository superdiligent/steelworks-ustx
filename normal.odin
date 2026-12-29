package ustx

import "base:runtime"
import "core:math"
import "core:math/linalg"
//
// For reference and as background to the procs below, distinguishing
// dot vs cross product looks something like this:
//    vx vy vz
// tx  ⋅  ⨯  ⨯
// ty  ⨯  ⋅  ⨯
// tz  ⨯  ⨯  ⋅
//
// ⋅ produces a scalar which describes interactions between *similar*
//   dimensions, so we add up the products for the pairs at each shared
//   position.
//
// ⋅ = tx*vx + ty*vy + tz*vz
//
// ⨯ produces a new vector which describes interactions between
//   *different* dimensions (every combination), so we subtract the
//   products for the different pairs moving from left to right and
//   wrapping around i.e. x > y > z > x, and the left hand operand goes
//   first.
//
// So for each multiplication of pairs, the value goes into the component
// it *does not operate on*, and the sign will indicate whether (while
// wrapping as needed) you have to take one or two steps in that cycle.
//
// * 1 step  = +
// * 2 steps = -
//
// tx * vx is skipped
// tx * vy produces into the z axis and x->y is a single step, hence +z
// tx * vz produces into the y axis and x->z is two steps, hence -y
//
// ty * vx produces into the z axis and y->x is two steps, hence -z
// ty * vy is skipped
// ty * vz produces into the x axis and y->z is a single step, hence +x
//
// tz * vx produces into the y axis and z->x is a single step, hence +y
// tz * vy produces into the x axis and z->y is two steps, hence -x
// tz * vz is skipped
//
// t ⨯ v = (
//   x := + (ty * vz) - (tz * vy)
//   y := + (tz * vx) - (tx * vz)
//   z := + (tx * vy) - (ty * vx)
// )
//

//
// Two faces that share a vertex are shaded as a smooth surface where
// they meet if the angle is smaller than this. Above this angle the edge
// will appear sharp.
//
SMOOTH_ANGLE_DEG :: 65
//
// A triangle is laid out with the points labelled counter-clockwise in
// the direction of the face normal (seen from the outside).
//
//                  C (1, 4, 2)
//                  /\
//                 /  \
//                /    \
//               /      \
//              /        \
//             /__________\ B (4, 2, 1)
//  (1, 2, 1) A ---------->
//
// Let's take two edges in relation to a shared corner, and turn them into
// vectors from the corner A.
//
//  e1 := b - a = (4, 2, 1) - (1, 2, 1) = (3, 0, 0)
//  e2 := c - a = (1, 4, 2) - (1, 2, 1) = (0, 2, 1)
//
// The cross product of two vectors (e1, e2) is a new vector which is
// perpendicular to the face.
//
//  e1 x e2 = (3, 0, 0) x (0, 2, 1)
//
// For x we consider, y & z, for y we consider z & x, for z we consider x
// & y.
//
//  x := (e1y * e2z) - (e1z * e2y) = (0 * 1) - (0 * 2) = +0
//  y := (e1z * e2x) - (e1x * e2z) = (0 * 0) - (3 * 1) = -3
//  z := (e1x * e2y) - (e1y * e2x) = (3 * 2) - (0 * 0) = +6
//
// This tells us the direction of the normal (and technically 2x its area)
// but we actually want a normalized vector just representing the
// direction. To do this we want the length of the vector to be 1 which
// means its components need to be scaled down such that their squares
// added together add up to 1.
//
face_normal :: proc(mesh: ^Mesh, face: Triangle) -> Normal3D {
	a := mesh.verts[face.verts[0]].position
	b := mesh.verts[face.verts[1]].position
	c := mesh.verts[face.verts[2]].position

	return linalg.normalize(linalg.cross(b - a, c - a))
}
//
// When we lay out a triangle face with 3 vertices A, B, C and we
// consider one particular vertex, we have two edges running from this
// vertex and one edge opposite to the vertex (essentially the hypotenuse
// if right-angled).
//
// We can relabel our vertices from A, B, C to H(ere), N(ext), P(rev) by
// considering that we always travel counter clockwise.
//
// Note that this is a different example triangle from before.
//
//                  P (1, 4, 2)
//                  /\
//                 /  \
//             E2 /    \
//               /      \
//              /        \
//             /__________\ N (4, 2, 1)
//  (1, 2, 3) H     E1
//
// Sometimes you might label E1 "along" and E2 "back" but this (imo) would
// imply a direction arriving back at "here" from "back" which is
// precisely wrong since both edges must be considered to travel *from*
// "here" so I won't personally use that naming for the edges to avoid
// confusion.
//
// We are seeking the angle θ at H.
//
face_corner_angle :: proc(mesh: ^Mesh, face: Triangle, corner_idx: int) -> f32 {
	//
	// So, let's get the E1 and E2 vectors (edges) first of all. We start
	// by working out based on the provided corner index, which vertex
	// within the triangle is here, next and prev within the given
	// triangle face
	//
	// We call it a corner because a vertex is some absolute position in
	// space, but a corner is what a face *has*.
	//
	// That corner references / sits at some vertex position.
	//
	here := mesh.verts[face.verts[corner_idx]].position
	next := mesh.verts[face.verts[(corner_idx + 1) % 3]].position
	prev := mesh.verts[face.verts[(corner_idx + 2) % 3]].position

	e1 := next - here
	e2 := prev - here
	//
	// e1 := (4, 2, 1) - (1, 2, 3) = (3, 0, -2)
	// e2 := (1, 4, 2) - (1, 2, 3) = (0, 2, -1)
	//
	// This now essentially treats H as origin, and e1 & e2 as two
	// vectors from origin. At this point we want to re-scale them so
	// that their length is always 1 in order to simplify downstream
	// calculations.
	//
	e1 = linalg.normalize(e1)
	e2 = linalg.normalize(e2)
	//
	// Within normalize, we applied pythagoras theorem but in 3D space
	// in order to calculate the length of each vector so that we can
	// normalize.
	//
	// m1 = sqrt(
	//   |x|^2 +
	//   |y|^2 +
	//   |z|^2
	// )
	// m1 = sqrt(
	//   3^2 +
	//   0^2 +
	//   2^2
	// )
	// m1 = sqrt(9 + 0 + 4) = sqrt(13) = 3.6055...
	// m2 = 2.2360...
	//
	// It's worth noting that the internal portion of pythagoras theorem
	// is equivalent to the dot (not cross) product i.e.
	//
	// e1 ⋅ e1
	//   = [ x, y, z ] ⋅ [ x, y, z ]
	//   = (x*x) + (y*y) + (z*z)
	//   = x^2 + y^2 + z^2
	//
	// Hence,
	// m1 = sqrt(dot(e1, e1))
	//
	// And finally the normalization divides the original vector by its
	// magnitude, re-scaling it so the magnitude |v| is 1 i.e.
	//
	// e1 = e1 / m1 = (3, 0, -2) / 3.6055... ~ (0.832, 0, -0.555)
	// e2 = e2 / m2 = (0, 2, -1) / 2.2360... ~ (0, 0.894, -0.447)
	//
	cos_theta := linalg.dot(e1, e2)
	//
	// Taking the dot product between two vectors of length 1 gives us
	// their cos(θ) for reasons I don't fully understand intuitively
	// just yet.
	//
	// (0.832, 0, -0.555) ⋅ (0, 0.894, -0.447) ~ 0 + 0 + 0.248
	// cos(θ) = 0.248 ~> θ = 75.6 deg
	//
	// We apply the clamp here because floating point arithmetic could
	// push the value outside its boundaries in some edge cases, and
	// acos cannot answer for such values.
	//
	return math.acos(clamp(cos_theta, -1, 1))
}

mesh_vertex_corners :: proc(mesh: ^Mesh, allocator := context.allocator) -> ([]int, []int) {
	// Establishes which face corners sit on each vertex
	//
	// Each vertex is a corner in 1..N faces where N could be any
	// positive whole number. As such we start by building an index,
	// which tells us for each vertex, where its face corners begin in
	// the larger slice.
	//
	starts := make([]int, len(mesh.verts) + 1, allocator)

	for face in mesh.faces {
		for vert_idx in face.verts {
			//
			// Here, `vert_idx` is an unsigned integer index in the
			// mesh.verts, telling us which vertex this corner sits at.
			//
			// When we observe some vertex index `vert_idx` we know that
			// it needs to appear one more time, which should shuffle the
			// value at `starts[vert_idx + 1]` up by one, as it will sit
			// later in the corner list.
			//
			// But this starts[vert_idx + 1] is just a counter of how many
			// times the vertex vert_idx appeared as a corner, we will
			// still need to accumulate them up into a running sum
			// afterwards.
			//
			starts[vert_idx + 1] += 1
		}
	}
	//
	// Now we do the running sum on top of our offsets that we collected
	// already. Each `starts[vert_idx + 1]` should have `starts[vert_idx]`
	// added to its value.
	//
	// Once this is done we have our index for the corners.
	//
	for vert_idx in 0 ..< len(mesh.verts) {
		starts[vert_idx + 1] += starts[vert_idx]
	}
	//
	// Every face has 3 corners, but they could be shared or independent
	// vertices.
	//
	corners := make([]int, len(mesh.faces) * 3, allocator)
	filled := make([]int, len(mesh.verts), context.temp_allocator)
	//
	// We use filled here to track how many of the corners this vertex
	// represents we have already written in order to make sure we write
	// to the correct corner index.
	//
	for face, face_idx in mesh.faces {
		for vert_idx, corner_idx in face.verts {
			corners[starts[vert_idx] + filled[vert_idx]] = face_idx * 3 + corner_idx
			filled[vert_idx] += 1
		}
	}

	delete(filled, context.temp_allocator)
	return starts, corners
}

mesh_corner_normals :: proc(mesh: ^Mesh, buf: []Normal3D) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()

	facing := make([]Normal3D, len(mesh.faces), context.temp_allocator)
	angles := make([]f32, len(mesh.faces) * 3, context.temp_allocator)
	//
	// Work out the face direction (normal) and the corner angle only
	// once per face & corner, as each vertex could be used many times
	// for man corners across many faces.
	//
	for face, face_idx in mesh.faces {
		facing[face_idx] = face_normal(mesh, face)

		for corner_idx in 0 ..< 3 {
			angles[face_idx * 3 + corner_idx] = face_corner_angle(mesh, face, corner_idx)
		}
	}

	starts, corners := mesh_vertex_corners(mesh, context.temp_allocator)
	//
	// SMOOTH_ANGLE_DEG determines whether the angle between their
	// respective arrows (normals) should be rendered as sharp or smooth.
	//
	// We know that in general from our prior math that for two edges
	// (here they are face normals) of length 1, the dot product of the
	// edges is equal to cos(θ) hence we pre-compute the limit as the
	// cosine of our 65 deg threshold.
	//
	limit := math.cos(f32(SMOOTH_ANGLE_DEG) * math.RAD_PER_DEG)

	for face, face_idx in mesh.faces {
		for vert_idx, corner_idx in face.verts {
			sum: Vector3D = {0, 0, 0}

			for other_corner_idx in corners[starts[vert_idx]:starts[vert_idx + 1]] {
				other_face_idx := other_corner_idx / 3
				//
				// For every corner (of a face) sitting on the vertex
				// vert_idx, including the corner of *this* face.
				//
				// A large dot product implies a small angle. The dot
				// product measures "how much one vector points in the
				// direction of another", with equal lengths of 1
				// (specifically) this essentially simply measuring the
				// angle between them.
				//
				// For any two vectors of length 1, the dot product can
				// never produce a value exceeding 1 because vx <= 1 and
				// tx <= 1 i.e. 1 is the largest resulting value.
				//
				// And because increasing one component inherently
				// decreases another proportionally, to retain |v| = 1
				// and |t| = 1, the addition between those multiplications
				// also cannot add up to a sum beyond 1.
				//
				// And acos(1) is 0°. i.e. When you get your maximum dot
				// product, you get no angle at all. The vectors are then
				// maximally similar (the same length and no angle between
				// them).
				//
				// Options for e2 to work as examples, with relative
				// angles to e1:
				//
				//          (b) 90°
				//   (c) 120°  |   (a) 60°
				//        \    |    /
				//         \   |   /
				//          \  |  /
				//           \ | /
				//            \|/____________ 0° (e1)
				//
				// x = r*cos(θ), y = r*sin(θ)
				// x = 1*cos(θ), y = 1*sin(θ)
				// x = cos(60) = 0.5
				// y = sin(60) ~ 0.866
				// E1. (1, 0)
				// E2a (0.5, 0.866)
				// E2b (0, 1)
				// E2c (-0.5, 0.866)
				//
				// dot(E1, E2a) = 0.5  -> acos(0.5) = 60°
				// dot(E1, E2b) = 0    -> acos(0) = 90°
				// dot(E1, E2c) = -0.5 -> acos(-0.5) = 120°
				// acos(0.7) ~ 45.6°
				// acos(0.8) ~ 36.9°
				// acos(0.9) ~ 25.8°
				// acos(1)   = 0°
				//
				if linalg.dot(facing[face_idx], facing[other_face_idx]) > limit {
					//
					// The angle is within our smooth range. Let's use it
					// to blend.
					//
					sum += facing[other_face_idx] * angles[other_corner_idx]
				}
			}

			buf[face_idx * 3 + corner_idx] = linalg.normalize(sum)
		}
	}
}

place_normal :: proc(
	placements: []Bone_Placement,
	binding: Bone_Vertex_Binding,
	normal: Normal3D,
) -> Normal3D {
	a := linalg.mul(placements[binding.bones[0]].turn, normal)
	b := linalg.mul(placements[binding.bones[1]].turn, normal)

	return linalg.normalize(linalg.lerp(a, b, f32(binding.blend) / 255))
}
