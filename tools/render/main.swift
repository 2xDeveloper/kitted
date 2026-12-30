// Draws the app's 3D car off screen and saves a PNG, so a change to its shape can be checked without building the app.
//   render <style> <shot> <out.png> [reveal wire swarm scan swarmProgress underglow surfaceGrid]
// Styles are the cases of BodyStyle. Shots: hero side front rear rear34 top phone.
import AppKit
import SceneKit
import Metal

let args = CommandLine.arguments
let styleName = args.count > 1 ? args[1] : "coupe"
let shot = args.count > 2 ? args[2] : "hero"
let outPath = args.count > 3 ? args[3] : "/tmp/car.png"
let reveal = args.count > 4 ? Float(args[4])! : 1
let wireA = args.count > 5 ? Float(args[5])! : 0
let swarmA = args.count > 6 ? Float(args[6])! : 0
let scan = args.count > 7 ? Float(args[7])! : 2
let swarmP = args.count > 8 ? Float(args[8])! : 1

let t0 = Date()
let style = BodyStyle(rawValue: styleName) ?? .coupe
let stage = CarStage(style: style)
print("built in", Date().timeIntervalSince(t0))

stage.rig.reveal = reveal
stage.rig.wireAmount = wireA
stage.rig.swarmAmount = swarmA
stage.rig.scan = scan
stage.rig.swarmProgress = swarmP
stage.rig.lightsOn = 1
stage.gridGlow = 0.22
stage.underglowLevel = args.count > 9 ? Float(args[9])! : 0.0
stage.setUnderglow(CarPalette.underglow)
stage.rig.surfaceGrid = args.count > 10 ? Float(args[10])! : 0.0
stage.scrollFloor(0)

let L = stage.rig.bp.length
var size = CGSize(width: 1400, height: 800)
switch shot {
case "side": stage.setCamera(position: SIMD3(0, 0.8, 7.2), target: SIMD3(0, 0.62, 0), fov: 44)
case "front": stage.setCamera(position: SIMD3(6.5, 0.9, 0), target: SIMD3(0, 0.62, 0), fov: 30)
case "rear": stage.setCamera(position: SIMD3(-6.5, 1.0, 0), target: SIMD3(0, 0.62, 0), fov: 30)
case "rear34": stage.setCamera(position: SIMD3(-L * 1.1, 0.9, 3.5), target: SIMD3(-0.3, 0.6, 0), fov: 44)
case "top": stage.setCamera(position: SIMD3(0.01, 8, 0), target: SIMD3(0, 0, 0), fov: 44)
case "phone":
    size = CGSize(width: 430, height: 932)
    stage.setCamera(position: SIMD3(L * 1.0, 0.62, 3.1), target: SIMD3(0.35, 0.55, 0), fov: 46)
default: stage.setCamera(position: SIMD3(L * 1.05, 0.72, 3.7), target: SIMD3(0.2, 0.6, 0), fov: 44)
}

let device = MTLCreateSystemDefaultDevice()!
let renderer = SCNRenderer(device: device, options: nil)
renderer.scene = stage.scene
renderer.pointOfView = stage.cameraNode
let image = renderer.snapshot(atTime: 0.5, with: size, antialiasingMode: .multisampling4X)
guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("no image")
}
try png.write(to: URL(fileURLWithPath: outPath))
print("wrote", outPath, Date().timeIntervalSince(t0))
