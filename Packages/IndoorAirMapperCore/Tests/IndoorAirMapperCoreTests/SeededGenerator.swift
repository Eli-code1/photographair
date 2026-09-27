/// A tiny deterministic `RandomNumberGenerator` so property-style tests are reproducible: a
/// failure always reproduces from the same seed instead of depending on whichever random state
/// the test happened to run with.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        // xorshift64*, chosen only for speed and reproducibility, not cryptographic quality.
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }
}
