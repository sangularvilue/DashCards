// Generates a rotation-safe family of 5x5 binary codes for the cards.
// Every code differs from every other code (in all 4 rotations), and from its
// own rotations, in at least MIN_DIST cells.
const N = 5, BITS = N * N;
const MIN_DIST = Number(process.argv[2] || 9);
const WANT = Number(process.argv[3] || 64);

function rot90(c) { // clockwise
  let out = 0;
  for (let r = 0; r < N; r++) for (let col = 0; col < N; col++) {
    const bit = (c >>> (r * N + col)) & 1;          // old (r, col)
    const nr = col, nc = N - 1 - r;                  // new position
    if (bit) out |= 1 << (nr * N + nc);
  }
  return out >>> 0;
}
const pop = (x) => { let n = 0; while (x) { x &= x - 1; n++; } return n; };
const dist = (a, b) => pop((a ^ b) >>> 0);
function rots(c) { const r = [c]; for (let i = 0; i < 3; i++) r.push(rot90(r[r.length - 1])); return r; }
function transitions(c) {
  let t = 0;
  for (let r = 0; r < N; r++) for (let col = 0; col < N; col++) {
    const b = (c >>> (r * N + col)) & 1;
    // border of the tag is black (1): count transitions against it too
    const right = col + 1 < N ? (c >>> (r * N + col + 1)) & 1 : 1;
    const down = r + 1 < N ? (c >>> ((r + 1) * N + col)) & 1 : 1;
    if (b !== right) t++;
    if (b !== down) t++;
  }
  return t;
}
const accepted = [];
const acceptedRots = [];
const STEP = 9973; // walk the code space in a scrambled order
let v = 0x155555;
for (let i = 0; i < (1 << BITS) && accepted.length < WANT; i++) {
  v = (v + STEP * 2 + 1) & ((1 << BITS) - 1);
  const c = v >>> 0;
  const ones = pop(c);
  if (ones < 9 || ones > 16) continue;
  if (transitions(c) < 14) continue;
  const rs = rots(c);
  let ok = true;
  for (let a = 0; a < 4 && ok; a++) for (let b = a + 1; b < 4; b++) if (dist(rs[a], rs[b]) < MIN_DIST) { ok = false; break; }
  if (!ok) continue;
  for (const r of rs) { for (const o of acceptedRots) if (dist(r, o) < MIN_DIST) { ok = false; break; } if (!ok) break; }
  if (!ok) continue;
  accepted.push(c); acceptedRots.push(...rs);
}
console.error(`min distance ${MIN_DIST}: found ${accepted.length} codes`);
console.log(JSON.stringify(accepted));
