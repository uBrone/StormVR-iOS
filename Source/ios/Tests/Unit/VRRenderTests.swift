import Metal
import StormRender
import XCTest
import simd

/// Matemática da Sala VR. Os valores esperados vêm da geometria (pontos e ângulos conhecidos), não da implementação.
final class VRMathTests: XCTestCase {
    func testPerspectiveMapsNearAndFarToMetalDepth() {
        let p = VRMath.perspective(fovYDeg: 90, aspect: 1, near: 0.05, far: 60)
        let n = p * SIMD4<Float>(0, 0, -0.05, 1), f = p * SIMD4<Float>(0, 0, -60, 1)
        XCTAssertEqual(n.z / n.w, 0, accuracy: 1e-5)
        XCTAssertEqual(f.z / f.w, 1, accuracy: 1e-4)
        // FOV 90: um ponto a 45° para cima fica na borda de cima (y = 1)
        let e = p * SIMD4<Float>(0, 1, -1, 1)
        XCTAssertEqual(e.y / e.w, 1, accuracy: 1e-5)
    }

    /// Olho olhando para a frente da cena: x do olho = x da cena, cima = z da cena, frente (−z do olho) = y da cena.
    private let lookingForward = simd_float3x3(columns: (SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0)))

    func testViewPutsSceneFrontInFrontOfTheEye() {
        let v = VRMath.view(eyeToScene: lookingForward, head: .zero, shift: 0)
        let q = v * SIMD4<Float>(0, 3, 0, 1)                 // 3 m à frente na cena
        XCTAssertEqual(q.x, 0, accuracy: 1e-6); XCTAssertEqual(q.y, 0, accuracy: 1e-6); XCTAssertEqual(q.z, -3, accuracy: 1e-6)
        let r = v * SIMD4<Float>(1, 3, 0.5, 1)               // à direita e acima
        XCTAssertEqual(r.x, 1, accuracy: 1e-6); XCTAssertEqual(r.y, 0.5, accuracy: 1e-6)
    }

    func testViewFollowsHeadPositionAndEyeShift() {
        let v = VRMath.view(eyeToScene: lookingForward, head: SIMD3(0.2, 0, 0.1), shift: 0)
        let q = v * SIMD4<Float>(0.2, 3, 0.1, 1)             // ponto bem à frente da cabeça deslocada
        XCTAssertEqual(q.x, 0, accuracy: 1e-6); XCTAssertEqual(q.y, 0, accuracy: 1e-6)
        // olho esquerdo (shift +ipd/2): a cena aparece deslocada para a direita
        let l = VRMath.view(eyeToScene: lookingForward, head: .zero, shift: VRMath.eyeShift(ipdMm: 64, eye: 0))
        XCTAssertEqual((l * SIMD4<Float>(0, 3, 0, 1)).x, 0.032, accuracy: 1e-6)
        XCTAssertEqual(VRMath.eyeShift(ipdMm: 64, eye: 1), -0.032, accuracy: 1e-7)
    }

    func testViewTurnedRightSeesRightWallInFront() {
        // cabeça virada 90° para a direita: a frente do olho é +x da cena
        let turned = simd_float3x3(columns: (SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(-1, 0, 0)))
        let q = VRMath.view(eyeToScene: turned, head: .zero, shift: 0) * SIMD4<Float>(2, 0, 0, 1)
        XCTAssertEqual(q.z, -2, accuracy: 1e-6); XCTAssertEqual(q.x, 0, accuracy: 1e-6)
    }

    func testLensWithoutDistortionIsIdentityAndCenterIsFixed() {
        for uv in [SIMD2<Float>(0.25, 0.5), SIMD2(0.1, 0.2), SIMD2(0.9, 0.7)] {
            let s = VRMath.lensSample(uv: uv, k1: 0, k2: 0, eyeAspect: 1, sep: 0)
            XCTAssertEqual(s!.x, uv.x, accuracy: 1e-6); XCTAssertEqual(s!.y, uv.y, accuracy: 1e-6)
        }
        let c = VRMath.lensSample(uv: SIMD2(0.75, 0.5), k1: 0.34, k2: 0.2, eyeAspect: 1, sep: 0)!
        XCTAssertEqual(c.x, 0.75, accuracy: 1e-6); XCTAssertEqual(c.y, 0.5, accuracy: 1e-6)
    }

    func testLensPincushionSamplesFurtherOutAndBlacksOutCorners() {
        // olho esquerdo, meio caminho até a borda de cima: r = 0,5 → r² = 0,25, fator 1 + 0,4·0,25 = 1,1
        let s = VRMath.lensSample(uv: SIMD2(0.25, 0.25), k1: 0.4, k2: 0, eyeAspect: 1, sep: 0)!
        XCTAssertEqual(s.y, 0.5 - 0.25 * 1.1, accuracy: 1e-6)
        XCTAssertEqual(s.x, 0.25, accuracy: 1e-6)
        XCTAssertNil(VRMath.lensSample(uv: SIMD2(0.01, 0.01), k1: 0.4, k2: 0, eyeAspect: 1, sep: 0))
    }

    func testSepMovesEachImageHalfTheAdjustment() {
        var o = VROptics(); o.sepMm = 10
        // 10 mm a 10 px/mm = 100 px no total, 50 px por imagem; tela de 1000 px → 0,05
        XCTAssertEqual(o.sepOffFrac(screenWidthPx: 1000, pixelsPerMm: 10), 0.05, accuracy: 1e-6)
        o.ipdMm = 200; o.k1 = 3; o.fovDeg = 10; o.clamp()
        XCTAssertEqual(o.ipdMm, 80); XCTAssertEqual(o.k1, 0.8); XCTAssertEqual(o.fovDeg, 60)
        XCTAssertFalse(VROptics().lensActive)
    }
}

final class VRScreenTests: XCTestCase {
    func testFlatScreenRayHitsAndUV() {
        var s = VRScreen(); s.curved = false
        let hit = s.intersect(origin: .zero, direction: SIMD3(0, 1, 0))!
        XCTAssertEqual(hit.x, 0, accuracy: 1e-6); XCTAssertEqual(hit.y, 0, accuracy: 1e-6)
        // centro da tela (s = 0, z = 0,5) é o meio da imagem
        let uv = s.uv(SIMD2(0, 0.5))!
        XCTAssertEqual(uv.x, 0.5, accuracy: 1e-6); XCTAssertEqual(uv.y, 0.5, accuracy: 1e-6)
        // canto superior esquerdo
        let tl = s.uv(SIMD2(-1.8, 0.5 + s.height / 2))!
        XCTAssertEqual(tl.x, 0, accuracy: 1e-6); XCTAssertEqual(tl.y, 0, accuracy: 1e-6)
        XCTAssertNil(s.uv(SIMD2(3, 0.5)))
        XCTAssertNil(s.intersect(origin: .zero, direction: SIMD3(0, -1, 0)))   // olhando para trás
    }

    func testCurvedScreenCenterAndRoundTrip() {
        var s = VRScreen(); s.distance = 3                     // curva, R = 3,75 m
        let c = s.point(s: 0, z: 0.5)
        XCTAssertEqual(c.x, 0, accuracy: 1e-6); XCTAssertEqual(c.y, 3, accuracy: 1e-5); XCTAssertEqual(c.z, 0.5)
        // todos os pontos da tela ficam a R do eixo de curvatura (0, 3 − R)
        let r = 1 / s.curveK
        let p = s.point(s: 1.2, z: 0)
        XCTAssertEqual(simd_length(SIMD2(p.x, p.y - (3 - r))), r, accuracy: 1e-4)
        // raio de um ponto qualquer volta à mesma coordenada
        for (a, z) in [(Float(1.2), Float(0.3)), (-1.5, 0.9), (0.4, -0.2)] {
            let q = s.point(s: a, z: z)
            let h = s.intersect(origin: SIMD3(0.05, 0, 0.02), direction: simd_normalize(q - SIMD3(0.05, 0, 0.02)))!
            XCTAssertEqual(h.x, a, accuracy: 1e-3); XCTAssertEqual(h.y, z, accuracy: 1e-3)
        }
    }

    func testMeshCoversTheWholeImage() {
        let s = VRScreen()
        let m = s.mesh(columns: 8)
        XCTAssertEqual(m.count, 2 * 9 * 5)
        XCTAssertEqual(m[3], 0); XCTAssertEqual(m[4], 0)                 // primeiro vértice: canto superior esquerdo
        XCTAssertEqual(m[m.count - 2], 1); XCTAssertEqual(m[m.count - 1], 1)
    }
}

final class VRInteractionTests: XCTestCase {
    func testPinchPointIsBetweenThumbAndIndexTips() {
        var pts = [Float](repeating: 0, count: 63)
        pts[12] = 0.1; pts[13] = 0.5; pts[14] = 0          // ponta do polegar (4)
        pts[24] = 0.2; pts[25] = 0.5; pts[26] = 0.1        // ponta do indicador (8)
        let p = VRHandCursor.pinchPoint(pts)!
        XCTAssertEqual(p.x, 0.15, accuracy: 1e-6); XCTAssertEqual(p.y, 0.5); XCTAssertEqual(p.z, 0.05, accuracy: 1e-6)
        XCTAssertNil(VRHandCursor.pinchPoint([]))
    }

    func testEyeThroughPinchHitsWhereItPoints() {
        var s = VRScreen(); s.curved = false; s.distance = 3
        // mão 0,5 m à frente, 0,1 m à direita: na tela a 3 m o raio chega a 0,6 m
        let h = VRHandCursor.hit(eye: .zero, pinch: SIMD3(0.1, 0.5, 0.1), screen: s)!
        XCTAssertEqual(h.x, 0.6, accuracy: 1e-5); XCTAssertEqual(h.y, 0.6, accuracy: 1e-5)
    }

    func testPointerClickFreezesThenDrags() {
        var p = VRPointer()
        XCTAssertEqual(p.update(uv: SIMD2(0.5, 0.5), pinch: false, now: 0, width: 1920, height: 1080), [.move(x: 960, y: 540)])
        XCTAssertEqual(p.update(uv: SIMD2(0.5, 0.5), pinch: false, now: 0.01, width: 1920, height: 1080), [])
        XCTAssertEqual(p.update(uv: SIMD2(0.5, 0.5), pinch: true, now: 0.02, width: 1920, height: 1080), [.down])
        // dentro dos 120 ms o cursor não anda (clique não vira arrasto)
        XCTAssertEqual(p.update(uv: SIMD2(0.6, 0.5), pinch: true, now: 0.1, width: 1920, height: 1080), [])
        // depois anda segurando (arrastar)
        XCTAssertEqual(p.update(uv: SIMD2(0.6, 0.5), pinch: true, now: 0.2, width: 1920, height: 1080), [.move(x: 1152, y: 540)])
        XCTAssertEqual(p.update(uv: SIMD2(0.6, 0.5), pinch: false, now: 0.3, width: 1920, height: 1080), [.up])
        // fora da tela não aperta
        XCTAssertEqual(p.update(uv: nil, pinch: true, now: 0.4, width: 1920, height: 1080), [])
    }
}

/// Desenho das mãos igual ao VrRenderer do Android (jointR, drawBone, palma com espessura) e shaders que compilam.
final class VRHandDrawingTests: XCTestCase {
    func testShadersCompile() throws {
        guard let dev = MTLCreateSystemDefaultDevice() else { throw XCTSkip("sem Metal neste ambiente") }
        XCTAssertNoThrow(try dev.makeLibrary(source: VRShaders.source, options: nil))
    }

    func testJointRadiiAreTheOriginalTimes088() {
        XCTAssertEqual(VRRenderer.jointR.count, 21)
        XCTAssertEqual(VRRenderer.jointR[0], 0.012 * 0.88, accuracy: 1e-7)
        XCTAssertEqual(VRRenderer.jointR[4], 0.0090 * 0.88, accuracy: 1e-7)
        XCTAssertEqual(VRRenderer.jointR[8], 0.0078 * 0.88, accuracy: 1e-7)
    }

    func testBoneGoesFromAToBWithRadiusR0() throws {
        let a = SIMD3<Float>(0.1, 0.2, 0.3), b = SIMD3<Float>(0.1, 0.25, 0.3)
        let m = try XCTUnwrap(VRRenderer.boneModel(a, b, r0: 0.01))
        let p0 = m * SIMD4<Float>(0, 0, 0, 1), p1 = m * SIMD4<Float>(0, 0, 1, 1), side = m * SIMD4<Float>(1, 0, 0, 1)
        XCTAssertLessThan(simd_distance(SIMD3(p0.x, p0.y, p0.z), a), 1e-6)
        XCTAssertLessThan(simd_distance(SIMD3(p1.x, p1.y, p1.z), b), 1e-6)
        XCTAssertEqual(simd_distance(SIMD3(side.x, side.y, side.z), a), 0.01, accuracy: 1e-6)
        XCTAssertNil(VRRenderer.boneModel(a, a, r0: 0.01))
    }

    /// `basis` do cenário: o quad de −0,5 a 0,5 vira um retângulo su × sv centrado em t (parede da frente a 5 m).
    func testRoomBasisPlacesTheWall() {
        let m = VRRenderer.basis(SIMD3(1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, -1, 0), SIMD3(0, 5, 0.5), 10, 5)
        let c = m * SIMD4<Float>(0.5, 0.5, 0, 1)
        XCTAssertEqual(c.x, 5, accuracy: 1e-6); XCTAssertEqual(c.y, 5, accuracy: 1e-6); XCTAssertEqual(c.z, 3, accuracy: 1e-6)
    }

    func testMeshesHaveTheOriginalSizes() {
        XCTAssertEqual(VRRenderer.buildCylinder().count, 8 * 6 * 6)        // 8 lados × 6 vértices × (posição + normal)
        XCTAssertEqual(VRRenderer.buildSphere().count, 6 * 8 * 6 * 6)      // 6 × 8 × 6 vértices × 6 floats
        var pts = [Float](repeating: 0, count: 63)
        for i in 0..<21 { pts[i * 3] = Float(i % 5) * 0.02; pts[i * 3 + 1] = Float(i / 5) * 0.02 }
        let palm = VRRenderer.palmMesh(pts)
        XCTAssertEqual(palm.count, 24 * 6)
        XCTAssertEqual(abs(palm[2] - palm[24 * 3 + 2]), 0.015, accuracy: 1e-5)   // duas camadas a ±7,5 mm
    }
}
