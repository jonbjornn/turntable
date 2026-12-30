# Working on Turntable

- **This repository is public.** Keep out of it everything about the apps that use it and the people who do: names, private models, server addresses, screenshots with someone's content. Test with models made in the tests, or ones in the public domain.
- Builds and tests run on GitHub's Macs, which are free for a public repository. Push and read the run; its `drawing` and `tour` artifacts have the pictures. Look at them after changing how anything is drawn.
- Check on Linux first: `swift test` there takes seconds and covers the camera, the layers, the numbers and the shader graphs' wiring.
- When RealityKit does something its documentation doesn't say, write a test that shows it and add a line to the README.
- Apps pin a commit of this package, so a change reaches them only when they ask for it. Keep `TurntableView`'s initializers working, or say in the commit what an app has to change.
