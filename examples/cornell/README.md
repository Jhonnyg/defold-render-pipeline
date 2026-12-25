# Cornell box with Surface GI

Open [game.project](game.project) in this directory as a separate Defold
project. It pins DRP 0.2.0-rc.1 and Lightbaker 0.3.0 with its host tools.
The main DRP project still opens Sponza.

1. Choose **Project → Fetch Libraries** and reopen the project.
2. Right-click [cornell.surfacegi](cornell/cornell.surfacegi) and choose
   **Preview Surface GI Setup**. The room is included, the moving sphere is
   skipped and the point light belongs to **Warm lamp** (group A).
3. Choose **Bake and Enable Surface GI in DRP** on the same file. Wait for
   the bake to finish, then build and run. Use a compute-capable platform
   with the DRP native extension. On Windows, use DirectX 12, Vulkan or
   OpenGL 4.3. The example requests OpenGL 4.3 when using OpenGL.

Press **I** to see just the bounced light. Look for red and green on the
sides of the white sphere. Press **I** again to return to the full scene.
Use **J** and **K** to dim and brighten the lamp. The direct lighting and
bounce change together. **F1 → Surface GI** lets you disable diffuse bounce
or adjust group A while the room is running.

The room, box and stationary sphere come from the Lightbaker Cornell
example. Here the renderer uses the surface transfer bake with up to 128
links per patch. The [smaller moving sphere](cornell/sphere.script) uses
one dynamic GI slot. The scene needs no lightmap or probe volume.

The stationary sphere has smooth normals. The bake uses 0.02 spacing
around it to keep the light gradient smooth, and 0.075 elsewhere. The
detail region starts just above the floor so the shadow stays on one grid.
If you move the sphere, move the detail region with it. For a smaller
bake, set **Local Detail → Fine Spacing** to zero and rebake.

Edit [cornell.collection](cornell/cornell.collection) and rebake after
changing static geometry or moving the lamp. To return to the original
project settings, right-click the setup and choose **Restore Previous
Project Settings**. Restore before deleting the generated files or
committing edits to the project.
