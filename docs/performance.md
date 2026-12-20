# Performance and resources

## Purpose
Early sizing of the hw before writing RTL. Assessment of whether the targets are achieveable.

## Target specification
| parameter | target |
|---|---|
| frame resolution | 800x600, RGB565|
| frame rate | - |
| scene | - |
| core clock | - |

## History
| change | result |
|---|---|
| Cornell box, first measurement | 9.3 passes/ray, stack 7, ~49 fps |
| bunny 3.4k / 7.5k, close-up | ≤ 13.3 passes/ray, stack ≤ 10, ≥ 34 fps

## Thread 1 :
### how many work we need per ray? 
| | per ray |
|---|---|
| node tests | 3.2 |
| triangle tests | 5.8 |
| culled stack pops | 0.23 |
| **passes** | **9.3** |

Pass = 1 pipeline slot (1 node test, 1 triangle test or 1 pop).

### estimate frame rate for an example scene
    passes/s     = cores * f_clk * util       = 3 * 200e6 * 0.8      = 480e6
    passes/frame = pixels * rays/px * passes  = 480000 * 2.2 * 9.3   ≈ 9.8e6
    fps          = 480e6 / 9.8e6              ≈ 49

Assumed: 3 cores, 200 MHz, 0.8 utilization,
2.2 rays/px = 1 primary + 2 shadow rays (shadow ray ≈ 0.6 of primary cost).
Only passes/ray is measured. Larger scenes → more passes/ray → lower fps.

### how deep should be traversal stack
    entry    = t_near 20 b + type 1 b + addr 16 b + count 3 b ≈ 40 b
    push     ≤ 3 entries per BVH4 level
    measured max = 7
    chosen   = 16  (>2x margin, power of 2: addr = ray_id ++ sp)
    cost     = rays_in_flight * 16 * 40 b = 64 * 16 * 40 ≈ 41 kb ≈ 2–3 M20K per core

Overflow: drop farthest entry → possible single wrong pixel.

### larger scenes
Stanford Bunny (McGuire archive, 144k tris) simplified and placed in the Cornell box.
Close-up = bunny scaled 1.5x, closer to camera (covers more of the frame).

| scene | tris | nodes | passes/ray | node / tri / culled | max stack | fps (est.) | diff. surfaces |
|---|---|---|---|---|---|---|---|
| Cornell | 356 | 57 | 9.3 | 3.2 / 5.8 / 0.23 | 7 | ~49 | 0 |
| + bunny 3.4k | 3 802 | 588 | 10.3 | 4.0 / 6.0 / 0.29 | 7 | ~44 | 0 |
| + bunny 7.5k | 7 897 | 1 249 | 10.0 | 3.7 / 5.9 / 0.32 | 7 | ~46 | 0 |
| close-up 3.4k | 3 802 | 595 | 12.9 | 5.3 / 6.9 / 0.67 | 8 | ~35 | 0 |
| close-up 7.5k | 7 897 | 1 228 | 13.3 | 6.2 / 6.3 / 0.74 | 10 | ~34 | 0 |

- 2x triangles → +0.4 passes/ray. Cost depends on screen coverage, not triangle count.
- worst case ~13 passes/ray → ~34 fps, still > 30.
- stack: max 10 / 16.
