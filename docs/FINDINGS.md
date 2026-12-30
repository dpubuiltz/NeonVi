# What we found out

December 2026, on a MacBook Pro 14" with M1 Pro.

- **Shapes:** the M1 only emulates mesh shaders. Running the mesh programs as compute work took the GPU time at the test spot from 83 to 71 ms, and the second form to 64 ms.
- **Long pauses** come with mesh programs that are new. Of the 5 second stretches without a new one, 11 % had a frame over 200 ms, with new ones 56 to 96 %. Silvex prepares 28,141 pipelines ahead of playing, but not the forms for the M1, so the prepare launcher makes 15,681 more.
- **The preparation can hang:** now and then a helper of the translator stops answering. The prepare launcher starts again after 90 seconds without progress, and the work goes on where it stopped.
- **3x:** Silvex counted pictures that were not drawn yet as waiting for the screen and dropped 40 % of the in-between pictures. Counting only drawn ones brought 41 to 44 pictures a second instead of 31 to 34. It costs 1.1 % of the real frames and 9.9 ms of delay.
- **Ghosting:** with "Quick response" every third picture jumped 2.8 times as far as the others. With it off the pictures are even.
- **Heat:** after about 15 minutes the chip gets about 21 W instead of 33 W, and everything slows down. Below 15 real frames the game's own clock falls behind, which feels like input lag.
- **Blurry road at high speed:** the game exchanges 84 to 105 textures a frame there. All its read queues have the same priority, so near and far cannot be told apart. Only faster frames make the road sharp sooner.
- **Mods** cost processor time in every frame: Kerosene 7.6 to 9.0 ms, ViceMenu 5.1 to 5.7 ms, SuperGTA 5.1 to 5.2 ms.
- **No help:** the older Metal 3 path is slower here and froze once.
