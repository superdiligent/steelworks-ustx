package ustx
//
// Position axes are guaranteed to always be written as x, y, z in the
// same right-handed system as Hammer for the Source engine.
//
// Combined                      | Positive               | Negative
//           +z   -y             |                 +z     |           -y
//            |   /              |                 |      |           /
//            |  /               |                 |      |          /
//            | /                |                 |      |         /
// +x ________|/________ -x      |      +x ________|      |        /________ -x
//           /|                  |                /       |       |
//          / |                  |               /        |       |
//         /  |                  |              /         |       |
//        /   |                  |             /          |       |
//      +y   -z                  |           +y           |      -z
//
// For the hand rule, your thumb is Z, your index finger is x and your
// middle finger is y.
//
// Positive rotation, for the positive end of any axis then runs counter
// clockwise.
//
Position3D :: [3]f32
//
// Three names for the same three numbers, to say what they mean. They
// are plain aliases, so they mix freely in maths without casts (a
// position minus a position is a vector, a position plus a vector is a
// position), and the compiler does not tell them apart.
//
// * Position3D: a place in the mesh, in metres from origin.
// * Vector3D:   a direction with a length, e.g. a move, an offset
//               between two positions, or a surface axis.
// * Normal3D:   a direction of length 1, e.g. which way a face faces.
//
Vector3D :: [3]f32
Normal3D :: [3]f32
//
// Origin should be used in a way where the mesh is "placed at" origin
// and the world can "turn around" the object e.g. under a persons feet,
// or under whatever point in the mesh it should turn, i.e. for a flag
// origin should sit under the base of the flag-pole, because that is
// what you "rotate".
//
ORIGIN_3D :: Position3D{0, 0, 0}

Vertex :: struct #packed {
	//
	// Positions in 3D will be recorded as metres from origin, in f32 which
	// gives us reduced precision the further you go from origin.
	//
	position: Position3D,
	binding:  Bone_Vertex_Binding, // {} is unresponsive to bones
}

Triangle :: struct #packed {
	//
	// A triangle has 3 vertices (corners), each corner should be mapped to
	// a uv coordinate (x,y) in UV_TILE_SIZE + 1 space (which we promise
	// will always fit in a u8).
	//
	// Imagine that a triangle face has an "inside" and an "outside". Only
	// the "outside" is drawn. If you are facing the "outside" of the
	// triangle, assign the labeles a, b and c counter-clockwise. This will
	// allow cross product maths to tell us the direction the triangle is
	// facing. If you then look at the material "from the inside out" it
	// would appear to be assigned clockwise. So the rotation direction of
	// how you define a, b and c basically tells us which side is the
	// outside of the triangle.
	//
	verts:   [3]u16, // index "pointers" to shared vertex definitions
	uvs:     [3][2]u8,
	surface: u8, // 0 = no surface, N = surfs[N - 1]
}
