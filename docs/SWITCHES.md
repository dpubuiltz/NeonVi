# Switches

Everything we added is off unless its switch is set. The launchers set the values shown here.

| Switch | Value | What it does |
|---|---|---|
| `WINMAC_MESH_COMPUTE` | `1` | The game's mesh programs run as compute work and are drawn as ordinary triangles. M1 and M2 only emulate mesh shaders. |
| `WINMAC_MESH_COMPUTE_INDEXED` | `1` | A corner shared by several triangles is worked out once. |
| `WINMAC_MESH_COMPUTE_PLANES` | `1` | Shape data is stored value by value, which the M1 writes faster. Needs `INDEXED`. |
| `WINMAC_MESH_COMPUTE_SORT` | `1` | The shape work of a batch is grouped by program. |
| `WINMAC_MESH_COMPUTE_CLEAN` | `1` | Every exact clean-up pass of the translator for the shape programs. |
| `WINMAC_MESH_COMPUTE_FAST` | `2` | Products without the zero test in the shapes, as in the engine's own mesh programs. |
| `WINMAC_MESH_COMPUTE_EMPTY` | `1` | A mesh draw of no groups keeps its place in the count. A fix for a case that never came up. |
| `WINMAC_SHADER_CLEAN_FOR` | `known` | The same clean-up passes for the 59 costliest compute programs. |
| `WINMAC_WIRE_COMPUTE` | `1` | Overhead wires: the shape is worked out once and drawn nine times, instead of nine emulated mesh draws. |
| `WINMAC_MESH_FORM_AHEAD` | `1` | Makes forms of new mesh programs ahead while playing. No gain measured. |
| `WINMAC_FORMS_READY` | `1` | Uses the forms made by the prepare launcher. One that is missing is made while playing. |
| `WINMAC_FG_LINE_DRAWN` | `1` | With 3x or 4x, only pictures that are really drawn count as waiting for the screen. |
| `WINMAC_FG_CRACKS` | `1` | Closes gaps and removes specks at the edges of in-between pictures. |
| `WINMAC_FG_STAY` | `1` | Light that stands still on something that moves stays in its place, such as the shade of the car. |

Preparing the shapes: `SILVEX_PREPARE=0 WINMAC_NATIVE_PREBUILD=0 WINMAC_PREWARM=only WINMAC_PREPARE_FORMS=1`, with the switches above.

For looking into problems only: `WINMAC_FG_LINE_LOG`, `WINMAC_FORMS_LOG`, `WINMAC_PIPE_TIMES`, `WINMAC_MESH_COMPUTE_STATS`.
