# Turntable

A 3D model on the whole screen of an iPhone or iPad, to turn with a finger and take apart layer by layer. It's written in SwiftUI on Apple's RealityKit, reads GLB files, and is a Swift package that an app can add.

![Four iPhone screens with a boom box: its finished look, as gray clay, its normals from the back, and zoomed in on how its maps wrap around it](docs/viewer.webp)

- **Ten layers:** the finished look, clay, color, normals, roughness, metallic, AO, glow, wireframe and UVs. One that a file doesn't have isn't shown.
- **A strip of live previews**, drawn from the angle the model was left at. A tap switches to a layer, and holding one only peeks at it.
- **Four sides**, straight on: front, left, back and right, as on a character sheet. Left and right are the model's own.
- **A list of objects**, for a model made of several: the tree in its file, with an eye to switch each one off. Holding an eye shows only that one, and a tap on the model finds what's there in the list.
- **Stats**, behind a small button: frames per second, how long each takes, memory, and what's being drawn.
- **Colors as they are in the file.** The Color layer has no light and no tone curve, and roughness and the like look as they do in a picture viewer. Tests compare what's drawn with the numbers in the file.
- **Large models.** One with 700,000 triangles and a 4096 px map is read and prepared off the main thread.
- **No power used** while the model stands still: it's drawn only when something changes.

It needs iOS 18. The package builds from iOS 17, so an app can start there and offer 3D where it works.

## Use

Add `https://github.com/jonbjornn/turntable` to an app by one of its commits, so that a change reaches the app only when you take it.

Where builds run by themselves, pass `-packageAuthorizationProvider netrc` to `xcodebuild`. Otherwise it looks for a GitHub password in the Mac's keychain before it downloads GLTFKit2, and waits until someone allows it.

```swift
import Turntable

.fullScreenCover(item: $model) { model in
    TurntableView(model.url) {
        // The top left corner is yours.
        Button("Close", systemImage: "xmark") { self.model = nil }
    }
}
```

An iPhone draws at most 60 frames a second in an app that doesn't ask for more. For 120, set `CADisableMinimumFrameDurationOnPhone` to true in its `Info.plist`.

The file has to be on the device. For a list that has no picture of a model yet, `TurntableView(url, leading: { … }, portrait: { image in … })` hands one over once the model is open.

To try it by itself, run `xcodegen` in `Demo` and open the project it makes. It opens the sample model or any GLB file.

## How it works

| File | What it does |
|---|---|
| `ModelData` | Reads the file with [GLTFKit2](https://github.com/warrenm/GLTFKit2) and lays it out as plain lists: every part in its place, rigged models in the pose they were saved in |
| `ModelMesh` | The mesh that all layers share. Its parts are the objects, so one is switched off by leaving its triangles out |
| `Figure` | Makes the textures and materials: a copy of the model for each layer, all drawing the same mesh |
| `Graph` | The small shaders for the layers that show a map, written as the text of a shader graph |
| `Stage` | The camera, the light and the model, drawn into any texture: the screen, a preview or a portrait |
| `Orbit` | How far it's turned, how close it is, and how it moves by itself |
| `Viewing`, `StageView`, `TurntableView`, `ObjectList` | What's chosen, the fingers, and everything around the model |
| `Meter` | Counts frames and time while the stats are open |

The camera and the lights stand still and the model turns, so the light falls from the same side of the picture whatever side is in front. Zooming narrows the lens instead of moving the camera, so it never ends up inside the model.

**What RealityKit doesn't say**, found by drawing and looking (macOS 27.3):

- `RealityRenderer` draws in Display P3. A layer or a picture that isn't marked so shows dull colors.
- Maps and tints are converted to Display P3 for you. A color that a shader graph works out isn't: it's taken as P3 already.
- An entity whose material had a texture keeps it when the next material has none. That's why every layer has a copy of its own.
- `UnlitMaterial(applyPostProcessToneMap: false)` takes the camera's tone curve back out of its colors. With the camera's curve off as well, they're wrong; the two have to disagree.
- `LowLevelMesh.parts.replaceAll` switches parts of a mesh off in 0.15 ms on an M1, for every entity that draws it. Unlike a `MeshDescriptor`, a low-level mesh gets no tangents made for it, which a normal map needs.
- In a shader graph, `ND_RealityKitTexture2D` counts from the top of a map, while RealityKit's own materials count from the bottom.
- A graph's normals come in world or object space. `view` isn't there.
- `emissiveColor` adds its color to its map, where glTF multiplies them.
- On a virtual Mac, such as GitHub's, a graph that reads a map draws nothing. A simulator on the same machine draws it.

**Not yet:** playing animations, Draco compression and KTX2 textures. On iOS, a color map's completely clear points are black where a file wants them opaque: iOS multiplies a picture's colors by its opacity as it reads it, and nothing is left of theirs.

## Tests

`swift test` on a Mac draws models without a screen and checks the pixels. On Linux it runs what doesn't need RealityKit. After every push GitHub runs both, the drawing on an iPhone simulator, goes through the demo app with a picture of each step, and archives it as it would ship. The pictures are kept with the run for five days.

## Thanks

[GLTFKit2](https://github.com/warrenm/GLTFKit2) by Warren Moore, under the MIT license, reads the files. The boom box is [Microsoft's glTF sample](https://github.com/KhronosGroup/glTF-Sample-Assets/tree/main/Models/BoomBox), in the public domain.
