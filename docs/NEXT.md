# What is new in this branch

Four short runs by script on 30 December 2026: standing at the same spot with the camera thrown left and right, one minute each, no GPU errors. Nobody has played with it yet.

| Run | Switches | Real frames a second | GPU time a frame |
|---|---|---|---|
| as in `main` | none of the new ones | 15.4 | 60.1 ms |
| less processor load | `WINMAC_SPIN_REST=200 WINMAC_MIXER_FILTER=1` | 15.6 | 58.4 ms |
| plus the fix for sudden turns | `WINMAC_FG_SUDDEN=1` | 15.7 | 58.4 ms |
| Fast instead of the fix | `WINMAC_FG_SMART_ANY=1 SILVEX_FG_METHOD=fast` | 14.4 | 63.7 ms |

Smart (`SILVEX_FG_METHOD=flow`) ran in an earlier comparison: 13.5 real frames against 14.6 without it. The first three rows are too close together to call any of them faster.

- `WINMAC_SPIN_REST=200`: a thread of the game that asks up to 490,000 times a second whether it may go on rests 200 microseconds between its looks. Saves about 0.3 of 5.9 busy cores.
- `WINMAC_MIXER_FILTER=1`: already in Silvex, but off. The sound mixer needs 29 % of a core instead of 37 to 43 %.
- `WINMAC_FG_SUDDEN=1`: fewer torn outlines when a turn starts suddenly. Needs `WINMAC_FG_CRACKS=1 WINMAC_FG_STAY=1`.
- `WINMAC_FG_SMART_ANY=1`: opens Silvex's Smart and Fast for every Apple chip and for 3x. Silvex allows them on the M5 only.

Wrong pixels in in-between pictures, worked out outside the game:

| Scene | as in `main` | fix for sudden turns | Fast |
|---|---|---|---|
| turn out of a standstill | 5.05 % | 2.46 % | 4.65 % |
| steady turn, 10 degrees a frame | 3.81 % | 2.91 % | 4.04 % |
| steady turn, 20 degrees a frame | 9.49 % | 9.02 % | 9.09 % |
| quick turn recorded in the game | 9.57 % | 9.62 % | 9.59 % |

Not checked: sound by ear, driving, night, and how even the pictures are on a lit screen.
