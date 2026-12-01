// Generated from src/codes-data.ts (the web app). Do not edit by hand.
// 5x5 data cells inside a black border; bit (r*5+c) = 1 means that cell is black.

public enum CodeData {
    public static let codes: [UInt32] = [
        0x11b5c0f, 0x043ddd8, 0x065a10b, 0x1c61a9b, 0x1306cfe, 0x1fbc702, 0x115899e, 0x0f11c28,
        0x19b3168, 0x111c274, 0x0c9d086, 0x02bc219, 0x0a4ebd9, 0x0b5d852, 0x1bded2c, 0x1da44d0,
        0x0c0aff4, 0x1b619ac, 0x0a96224, 0x1dd8469, 0x1125fc1, 0x07a95f2, 0x129a1c0, 0x1da8b1c,
        0x00ea8d7, 0x18adef6, 0x10ba927, 0x14b76b2, 0x1f59599, 0x099e771, 0x1269216, 0x040f179,
        0x0e61d6b, 0x0c5450d, 0x134fac0, 0x0c52cbf, 0x15b0333, 0x180bc29, 0x18073ec, 0x131386b,
        0x00b694c, 0x087824e, 0x0626718, 0x19df3a6, 0x04acf97, 0x1ef34a9, 0x0a1bde3, 0x0b2353f,
        0x1e89697, 0x1484ee8, 0x04d8bcf, 0x10c787a, 0x0762f7d, 0x159d5ac, 0x0c66b52, 0x163f884,
        0x0904fce, 0x1587122, 0x12f8fe3, 0x172e7d6, 0x1161a67, 0x19eef40, 0x17af48a, 0x18716d4,
    ]
    /// prefixDistance[k-1] = smallest difference (in cells) among cards 1...k, any rotation.
    public static let prefixDistance: [Int] = [12, 12, 12, 12, 11, 11, 10, 10, 10, 10, 10, 10, 10, 10, 10, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 9, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8]
}
