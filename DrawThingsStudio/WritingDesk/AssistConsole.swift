import RealityKit
import simd

/// The Assist controls on the desk, beside the machine: a lever that runs the
/// operation, a dial that picks it (its name on a plate below), and three
/// breakers that save the prompt or send it on.
///
/// A sloped brass-edged panel on a bronze base, between the machine and the
/// tubes, close to the screen so the close-up can frame both tightly. It
/// knows nothing about Assist itself: the view asks which control is under the
/// pointer and does the work. Local space is the machine's.
@available(macOS 15, *)
@MainActor
final class AssistConsole {
    enum Control: Equatable, CaseIterable {
        case lever, dial, save, generate, styleBrowser

        /// The status line while the pointer is over it.
        func describe(operation: String, running: Bool) -> String {
            switch self {
            case .lever: return running ? "Lever: pull to stop" : "Lever: pull to run \(operation)"
            case .dial: return "Dial: turn to the next operation (\(operation))"
            case .save: return "SAVE breaker: save the prompt to your prompts folder"
            case .generate: return "GEN breaker: send the prompt to Generate"
            case .styleBrowser: return "STYLE breaker: start a Style Browser set with the prompt"
            }
        }
    }

    let root = Entity()

    /// Held down while Assist runs and while it prints.
    var leverHeld = false

    private let centre = SIMD3<Float>(0.31, AssistConsole.riserHeight, 0.08)
    /// The console stands on a pedestal this tall, nearer the screen's height,
    /// so the close-up can frame both without reaching down to the desk.
    private static let riserHeight: Float = 0.07
    private var riser: Float { Self.riserHeight }
    private let panel = Entity()
    private let panelTilt: Float = 0.8
    private let lever = Entity()
    private let dial = Entity()
    private var nameplate: ModelEntity?
    /// The engraved plates and their sizes, kept sharp under the painted look.
    private var plates: [(entity: ModelEntity, size: SIMD2<Float>)] = []
    private var nameplateText = ""
    private var dialAngle: Float = 0
    private var dialTarget: Float = 0
    private var leverAngle: Float = AssistConsole.leverRest
    private var leverKick: Float = 0
    private static let leverRest: Float = -0.45
    private static let leverPulled: Float = 0.55

    private struct Switch {
        let control: Control
        let holder: Entity
        let pivot: Entity
        var isUp: Bool
        var angle: Float
    }
    private var switches: [Switch] = []
    private let switchThrow: Float = 0.35
    /// The entity whose bounds stand for each control when picking.
    private var targets: [(Control, Entity)] = []
    /// An amber pilot lamp on the back: dim at rest, bright while Assist works.
    /// Two lamps, one shown at a time: switching entities on and off is
    /// reliable where swapping a glow material at run time has not been.
    private var pilotDim: ModelEntity?
    private var pilotBright: ModelEntity?
    private var pilotLit = false

    init() {
        root.position = centre
        buildBase()
        buildLever()
        buildDial()
        buildSwitches()
        targets = [(.lever, lever), (.dial, dial)] + switches.map { ($0.control, $0.holder) }
        // Taken at rest, so a pulled lever or thrown breaker doesn't move the
        // close-up's framing while the camera holds it.
        restControls = targets.reduce(BoundingBox.empty) { $0.union($1.1.visualBounds(recursive: true, relativeTo: root)) }
    }

    /// The controls' at-rest bounds, in the console's own space.
    private var restControls = BoundingBox.empty

    /// What the close-up must keep in frame: the lever, dial and breakers at
    /// rest and their plates, without the base and cheeks round them.
    var framingBounds: BoundingBox {
        let m = root.transformMatrix(relativeTo: nil)
        var box = BoundingBox.empty
        for x in [restControls.min.x, restControls.max.x] {
            for y in [restControls.min.y, restControls.max.y] {
                for z in [restControls.min.z, restControls.max.z] {
                    let p = m * SIMD4<Float>(x, y, z, 1)
                    box.formUnion(SIMD3<Float>(p.x, p.y, p.z))
                }
            }
        }
        for corners in plateCorners { for corner in corners { box.formUnion(corner) } }
        return box
    }

    // MARK: - Building

    @discardableResult
    private func add(_ mesh: MeshResource, _ material: any RealityKit.Material,
                     at position: SIMD3<Float>, to parent: Entity) -> ModelEntity {
        let e = ModelEntity(mesh: mesh, materials: [material])
        e.position = position
        parent.addChild(e)
        return e
    }

    private func buildBase() {
        if let pool = SurfaceTextures.contactShadow("shade-console", size: [0.18, 0.15], corner: 0.008, spread: 0.03) {
            pool.position = [0, 0.0008 - riser, 0]
            root.addChild(pool)
        }
        // The pedestal: a bronze column on a brass foot, down to the desk.
        add(.deskBox(size: [0.15, riser, 0.12], bevel: 0.004), DeskMaterials.darkBronze, at: [0, -riser / 2, 0], to: root)
        add(.deskBox(size: [0.17, 0.008, 0.14], bevel: 0.002), DeskMaterials.brass, at: [0, 0.004 - riser, 0], to: root)
        // A low plinth, and a back wall that holds the panel up toward the
        // writer. The panel's front edge must stay above the plinth, or the
        // plinth swallows the front of the panel (it hid the breaker tags).
        add(.deskBox(size: [0.18, 0.026, 0.15], bevel: 0.004), DeskMaterials.darkBronze, at: [0, 0.013, 0], to: root)
        add(.deskBox(size: [0.18, 0.13, 0.02], bevel: 0.003), DeskMaterials.darkBronze, at: [0, 0.065, -0.066], to: root)
        add(.deskBox(size: [0.186, 0.008, 0.156], bevel: 0.002), DeskMaterials.brass, at: [0, 0.004, 0], to: root)

        // Pilot lamp in a brass bezel, at the back of the panel between the
        // dial and the lever.
        add(.deskCylinder(height: 0.005, radius: 0.010, bevel: 0.0015), DeskMaterials.brass,
            at: [0.016, 0.0025, -0.064], to: panel)
        pilotDim = add(.deskSphere(radius: 0.0068), DeskMaterials.glow(1.0, 0.55, 0.18, intensity: 0.8),
                       at: [0.016, 0.006, -0.064], to: panel)
        let bright = add(.deskSphere(radius: 0.0068), DeskMaterials.glow(1.0, 0.62, 0.22, intensity: 6),
                         at: [0.016, 0.006, -0.064], to: panel)
        bright.isEnabled = false
        pilotBright = bright

        // A little warm light of its own, or it sits in the dark beside the tubes.
        let lamp = Entity()
        lamp.position = [-0.02, 0.22, 0.10]
        lamp.components.set(PointLightComponent(cgColor: CGColor(srgbRed: 1.0, green: 0.78, blue: 0.52, alpha: 1),
                                                intensity: 900, attenuationRadius: 0.45))
        root.addChild(lamp)

        panel.position = [0, 0.09, 0.002]
        panel.orientation = simd_quatf(angle: panelTilt, axis: [1, 0, 0])
        root.addChild(panel)
        // Side cheeks fill the wedge under the sloped panel. Their lower ends
        // run down into the plinth and the desk, where nothing sees them.
        for x in [-0.087, 0.087] as [Float] {
            add(.deskBox(size: [0.008, 0.08, 0.16], bevel: 0.002), DeskMaterials.darkBronze, at: [x, -0.044, 0], to: panel)
        }
        add(.deskBox(size: [0.18, 0.008, 0.16], bevel: 0.0025), DeskMaterials.iron, at: [0, -0.004, 0], to: panel)
        // Brass edging round the panel.
        for (size, position) in [
            (SIMD3<Float>(0.186, 0.006, 0.008), SIMD3<Float>(0, 0.001, -0.079)),
            (SIMD3<Float>(0.186, 0.006, 0.008), SIMD3<Float>(0, 0.001, 0.079)),
            (SIMD3<Float>(0.008, 0.006, 0.16), SIMD3<Float>(-0.091, 0.001, 0)),
            (SIMD3<Float>(0.008, 0.006, 0.16), SIMD3<Float>(0.091, 0.001, 0)),
        ] {
            add(.deskBox(size: size, bevel: 0.0015), DeskMaterials.brass, at: position, to: panel)
        }
        // Rivets at the corners.
        let rivet = MeshResource.deskSphere(radius: 0.003, segments: 8, rings: 5)
        for x in [-0.083, 0.083] as [Float] {
            for z in [-0.071, 0.071] as [Float] {
                add(rivet, DeskMaterials.brass, at: [x, 0.001, z], to: panel)
            }
        }
    }

    /// A tall copper lever with a black knob, in a brass quadrant, at the right.
    private func buildLever() {
        let mount = SIMD3<Float>(0.052, 0, -0.02)
        add(.deskBox(size: [0.03, 0.012, 0.07], bevel: 0.003), DeskMaterials.brass, at: mount + [0, 0.005, 0], to: panel)
        add(.deskBox(size: [0.008, 0.006, 0.062], bevel: 0.002), DeskMaterials.iron, at: mount + [0, 0.011, 0], to: panel)

        lever.position = mount + [0, 0.012, 0]
        panel.addChild(lever)
        add(.deskCylinder(height: 0.11, radius: 0.0045), DeskMaterials.copper, at: [0, 0.055, 0], to: lever)
        add(.deskSphere(radius: 0.014), DeskMaterials.pbr(0.03, 0.025, 0.02, metallic: 0, roughness: 0.35),
            at: [0, 0.115, 0], to: lever)
        add(.deskCylinder(height: 0.006, radius: 0.007), DeskMaterials.brass, at: [0, 0.1, 0], to: lever)
        // The axle, across the quadrant.
        let axle = add(.deskCylinder(height: 0.036, radius: 0.004), DeskMaterials.brass, at: mount + [0, 0.012, 0], to: panel)
        axle.orientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
        lever.orientation = simd_quatf(angle: leverAngle, axis: [1, 0, 0])

        // RUN, on the panel in front of the quadrant.
        if let plate = SteamComputer.engravedPlate("RUN", size: [0.03, 0.012], metallic: 0.25, symbol: "play.fill") {
            plate.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            plate.position = [0.071, 0.0015, 0.0215]
            panel.addChild(plate)
            plates.append((plate, [0.03, 0.012]))
        }
    }

    /// A knurled brass dial with a white pointer, at the left, and the
    /// operation's name on a plate in front of it.
    private func buildDial() {
        let at = SIMD3<Float>(-0.035, 0, -0.041)
        add(.deskCylinder(height: 0.004, radius: 0.034), DeskMaterials.copper, at: at + [0, 0.002, 0], to: panel)
        // Tick marks round the dial.
        let tick = MeshResource.generateBox(size: [0.0025, 0.002, 0.007])
        for i in 0..<12 {
            let a = Float(i) / 12 * 2 * .pi
            let t = add(tick, DeskMaterials.ivory, at: at + [sin(a) * 0.029, 0.0045, cos(a) * 0.029], to: panel)
            t.orientation = simd_quatf(angle: a, axis: [0, 1, 0])
        }
        dial.position = at + [0, 0.004, 0]
        panel.addChild(dial)
        add(.deskCylinder(height: 0.016, radius: 0.021, bevel: 0.003), DeskMaterials.brass, at: [0, 0.008, 0], to: dial)
        add(.deskCylinder(height: 0.006, radius: 0.012, bevel: 0.0015), DeskMaterials.bronze, at: [0, 0.018, 0], to: dial)
        add(.generateBox(size: [0.004, 0.003, 0.016]), DeskMaterials.ivory, at: [0, 0.0175, 0.011], to: dial)
    }

    private func buildSwitches() {
        let row: [(Control, String, String, Float)] = [
            (.save, "SAVE", "square.and.arrow.down", -0.061),
            (.generate, "GEN", "photo", -0.018),
            (.styleBrowser, "STYLE", "paintpalette", 0.025),
        ]
        for (control, label, symbol, x) in row {
            let holder = Entity()
            holder.position = [x, 0, 0.05]
            panel.addChild(holder)
            add(.deskCylinder(height: 0.008, radius: 0.011, bevel: 0.002), DeskMaterials.brass, at: [0, 0.004, 0], to: holder)
            let pivot = Entity()
            pivot.position = [0, 0.008, 0]
            holder.addChild(pivot)
            add(.deskCylinder(height: 0.03, radius: 0.0034), DeskMaterials.copper, at: [0, 0.015, 0], to: pivot)
            add(.deskSphere(radius: 0.0068), DeskMaterials.ivory, at: [0, 0.031, 0], to: pivot)
            let angle = -switchThrow
            pivot.orientation = simd_quatf(angle: angle, axis: [1, 0, 0])
            switches.append(Switch(control: control, holder: holder, pivot: pivot, isUp: true, angle: angle))

            if let tag = SteamComputer.engravedPlate(label, size: [0.04, 0.012], metallic: 0.25, symbol: symbol) {
                // Lies on the panel, in front of its switch.
                tag.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
                tag.position = [x, 0.0015, 0.068]
                panel.addChild(tag)
                plates.append((tag, [0.04, 0.012]))
            }
        }
    }

    // MARK: - Driving it

    /// Shows the operation on the plate and turns the dial to its position.
    func setOperation(_ name: String, index: Int, count: Int) {
        let step = 2 * Float.pi / Float(max(count, 1))
        dialTarget = -Float(index) * step
        guard name != nameplateText else { return }
        nameplateText = name
        if let old = nameplate {
            old.removeFromParent()
            plates.removeAll { $0.entity === old }
        }
        // The turning arrow says the dial picks the operation named.
        if let plate = SteamComputer.engravedPlate(name.uppercased(), size: [0.10, 0.013], metallic: 0.25,
                                                   symbol: "arrow.clockwise") {
            plate.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            plate.position = [-0.035, 0.0012, 0.0]
            panel.addChild(plate)
            nameplate = plate
            plates.append((plate, [0.10, 0.013]))
        }
    }

    /// The lever goes down and comes back up on its own, unless it is held.
    func pullLever() { leverKick = 0.45 }

    func throwSwitch(_ control: Control) {
        guard let i = switches.firstIndex(where: { $0.control == control }) else { return }
        switches[i].isUp.toggle()
    }

    func update(dt: Float) {
        if leverHeld != pilotLit {
            pilotLit = leverHeld
            pilotBright?.isEnabled = pilotLit
            pilotDim?.isEnabled = !pilotLit
        }
        leverKick = max(0, leverKick - dt)
        let leverTarget = (leverHeld || leverKick > 0) ? Self.leverPulled : Self.leverRest
        leverAngle += (leverTarget - leverAngle) * (1 - exp(-dt * 14))
        lever.orientation = simd_quatf(angle: leverAngle, axis: [1, 0, 0])

        // Shortest way round to the dial's target.
        var delta = (dialTarget - dialAngle).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        if abs(delta) > 0.0005 {
            dialAngle += delta * (1 - exp(-dt * 12))
            dial.orientation = simd_quatf(angle: dialAngle, axis: [0, 1, 0])
        }

        let ease = 1 - exp(-dt * 22)
        for i in switches.indices {
            let target = switches[i].isUp ? -switchThrow : switchThrow
            guard abs(target - switches[i].angle) > 0.0005 else { continue }
            switches[i].angle += (target - switches[i].angle) * ease
            switches[i].pivot.orientation = simd_quatf(angle: switches[i].angle, axis: [1, 0, 0])
        }
    }

    // MARK: - Picking

    /// Each plate's four corners in world space, in order round its edge.
    var plateCorners: [[SIMD3<Float>]] {
        plates.map { plate in
            let m = plate.entity.transformMatrix(relativeTo: nil)
            let w = plate.size.x / 2, h = plate.size.y / 2
            return [[-w, h], [w, h], [w, -h], [-w, -h]].map { (c: SIMD2<Float>) in
                let p = m * SIMD4<Float>(c.x, c.y, 0, 1)
                return [p.x, p.y, p.z]
            }
        }
    }

    /// The breakers' stems and knobs as capsules in world space (a segment
    /// and a radius): what stands up off the panel in front of the nameplate.
    var breakerCapsules: [(from: SIMD3<Float>, to: SIMD3<Float>, radius: Float)] {
        switches.flatMap { s -> [(from: SIMD3<Float>, to: SIMD3<Float>, radius: Float)] in
            let m = s.pivot.transformMatrix(relativeTo: nil)
            func world(_ y: Float) -> SIMD3<Float> {
                let p = m * SIMD4<Float>(0, y, 0, 1)
                return [p.x, p.y, p.z]
            }
            return [(world(0), world(0.031), 0.0034), (world(0.031), world(0.031), 0.0068)]
        }
    }

    /// The middle of a control, in world space.
    func centre(of control: Control) -> SIMD3<Float>? {
        guard let entity = targets.first(where: { $0.0 == control })?.1 else { return nil }
        let bounds = entity.visualBounds(recursive: true, relativeTo: nil)
        return (bounds.min + bounds.max) / 2
    }

    /// The control a ray (in world space) meets first, if any.
    func control(along origin: SIMD3<Float>, direction: SIMD3<Float>) -> Control? {
        var best: (Control, Float)?
        for (control, entity) in targets {
            let bounds = entity.visualBounds(recursive: true, relativeTo: nil)
            // A little slack round small parts, so they aren't fiddly to hit.
            let pad = SIMD3<Float>(repeating: 0.006)
            guard let t = Self.hit(origin: origin, direction: direction, min: bounds.min - pad, max: bounds.max + pad)
            else { continue }
            if best == nil || t < best!.1 { best = (control, t) }
        }
        return best?.0
    }

    /// Ray against an axis-aligned box: the distance along the ray, or nil.
    nonisolated static func hit(origin: SIMD3<Float>, direction: SIMD3<Float>,
                                min lo: SIMD3<Float>, max hi: SIMD3<Float>) -> Float? {
        var near = -Float.infinity, far = Float.infinity
        for axis in 0..<3 {
            let d = direction[axis], o = origin[axis]
            if abs(d) < 1e-8 {
                if o < lo[axis] || o > hi[axis] { return nil }
                continue
            }
            var t0 = (lo[axis] - o) / d, t1 = (hi[axis] - o) / d
            if t0 > t1 { swap(&t0, &t1) }
            near = Swift.max(near, t0)
            far = Swift.min(far, t1)
            if near > far { return nil }
        }
        return far < 0 ? nil : Swift.max(near, 0)
    }
}
