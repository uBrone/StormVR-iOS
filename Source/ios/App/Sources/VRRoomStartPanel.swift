import StormCore
import StormInput
import SwiftUI

/// Tela inicial da Sala no celular (`buildStartPanel` do VrRoomActivity.kt): cabeçalho com "ENTRAR NO MODO VR", "TELA
/// CHEIA" e apoio, e as opções separadas nas mesmas abas, com os mesmos textos, chaves e padrões do original.
/// Adaptações ao iOS (registradas em docs/ios/REGISTRO_DO_PORT.md): botão Fechar (o iPhone não tem Voltar), aba S Pen
/// sem conteúdo.
struct VRRoomStartPanel: View {
    @ObservedObject var model: VRSessionModel
    var close: () -> Void

    private let settings = StormSettings()
    @State private var tab = 0
    @State private var handScale = StormSettings().handScale
    @State private var handFps = StormSettings().handMaxFps
    @State private var pcPos = StormSettings().sendHandPos
    @State private var pcPinch = StormSettings().sendHandPinch
    @State private var btFwd = BtForward.preference
    @State private var leanOn = StormSettings().leanOn
    @State private var leanCm = Double(StormSettings().leanCm)
    @State private var baroOn = StormSettings().baroOn
    @State private var baroGain = StormSettings().baroGain
    @State private var extrasSteam = StormSettings().extrasToSteam
    @State private var saberFixed = StormSettings().saberLookFixed
    @State private var support = false
    @State private var dotsMsg: String?

    static let tabs = ["🌐 Navegador", "🖥 Tela", "✋ Mãos e 6DoF", "🔭 Lente", "✒️ S Pen", "🎮 Modo PC", "⚙ Avançado"]
    private static let accent = Color(red: 157 / 255, green: 78 / 255, blue: 255 / 255)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                header
                tabBar
                Group {
                    switch tab {
                    case 0: pageNav
                    case 1: pageTela
                    case 2: pageMaos
                    case 3: pageLens
                    case 4: pageSpen
                    case 5: pagePc
                    default: pageAdv
                    }
                }
                .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .foregroundColor(.white)
        .background(Color(red: 9 / 255, green: 5 / 255, blue: 16 / 255).ignoresSafeArea())
        .sheet(isPresented: $support) { NavigationView { SupportView() } }
    }

    // MARK: cabeçalho (rola junto com as abas, como no original)

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                Button(action: close) { Image(systemName: "chevron.left").font(.title3) }
                Text("StormVR — Sala VR").font(.system(size: 22, weight: .bold)).frame(maxWidth: .infinity)
                Spacer().frame(width: 24)
            }
            Button { model.enterVr(fullscreen: false) } label: {
                Text("ENTRAR NO MODO VR").font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            }
            .background(Self.accent).cornerRadius(12)
            Button { model.enterVr(fullscreen: true) } label: {
                Text("TELA CHEIA (usar a tela toda do celular, toque direto)").font(.subheadline)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 48)
            }
            .background(Color.white.opacity(0.12)).cornerRadius(12)
            Button { support = true } label: {
                Text("💜  Me ajude a continuar melhorando o StormVR").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Self.accent))
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Self.tabs.indices, id: \.self) { i in
                    Button { tab = i } label: {
                        Text(Self.tabs[i]).font(.subheadline).padding(.horizontal, 12).padding(.vertical, 8)
                            .background(tab == i ? Self.accent : Color.white.opacity(0.08)).cornerRadius(18)
                    }
                }
            }
        }
    }

    // MARK: abas

    private var pageNav: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("https://www.google.com", text: $model.urlField)
                .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                .padding(10).background(Color.white.opacity(0.08)).cornerRadius(8)
            HStack {
                Button("Zoom −") { model.stepScale(1) }
                Text("Largura da página: \(Int(VRBrowser.widths[model.widthIdx])) px")
                    .foregroundColor(Color(white: 0.8)).frame(maxWidth: .infinity)
                Button("Zoom +") { model.stepScale(-1) }
            }
        }
    }

    private var pageTela: some View {
        VStack(alignment: .leading, spacing: 8) {
            head("Tela e mundo")
            check("Modo 3D (estéreo)", $model.sess.stereo)
            check("Tela curva", $model.prefsV.screen.curved)
            Text("Posição e rotação da tela").font(.system(size: 15)).padding(.top, 10)
            scrBar("Órbita em volta de você (← esquerda / direita →)", $model.prefsV.screen.az, -180...180)
            scrBar("Órbita para cima / baixo", $model.prefsV.screen.el, -80...80)
            scrBar("Girar a tela — esquerda/direita (eixo vertical)", $model.prefsV.screen.yaw, -180...180)
            scrBar("Girar a tela — inclinar para cima/baixo", $model.prefsV.screen.pitch, -180...180)
            scrBar("Girar a tela — rolar (eixo da tela)", $model.prefsV.screen.roll, -180...180)
            Button("Tela reta à frente (zerar)") {
                model.prefsV.screen.az = 0; model.prefsV.screen.el = 0; model.prefsV.screen.yaw = 0
                model.prefsV.screen.pitch = 0; model.prefsV.screen.roll = 0; model.applySettings()
            }
            check("Modo câmera (sem sala, só a tela flutuante)", $model.sess.passthrough)
            check("Modo leve (menos detalhes e resolução, mais FPS)", $model.sess.lite)
        }
    }

    private var pageMaos: some View {
        VStack(alignment: .leading, spacing: 8) {
            head("Rastreamento")
            check("Rastreamento de mãos", $model.sess.handsOn)
            check("Dedos na tela como controles (metade esquerda = esquerdo, direita = direito). Tocar = clique; segurar um instante e arrastar = mover a mira", $model.prefsV.fingerCtl, save: true)
            extras
            check("Ponteiro das mãos (bolinha na pinça)", $model.sess.handLasers)
            check("Rastrear as duas mãos (mais pesado; desmarcado = 1 mão, mais fluido)", $model.sess.twoHands)
            Text("3DoF/6DoF e controles Bluetooth: escolha na tela inicial do StormVR.").font(.footnote).foregroundColor(.gray)
            VStack(alignment: .leading) {
                Text("Tamanho da mão (calibra a distância das mãos): \(Int((handScale * 100).rounded()))%")
                Slider(value: $handScale, in: 0.8...1.3, step: 0.01) { e in if !e { settings.handScale = handScale; model.applySettings() } }
            }
            dots
        }
    }

    /// Fonte das mãos: mãos (câmera) OU controle 6DoF com bolinhas (prévia).
    private var dots: some View {
        let p = model.prefsV
        return VStack(alignment: .leading, spacing: 8) {
            Button(p.handSource == 1 ? "Fonte do 6DoF das mãos: CONTROLE COM BOLINHAS (prévia)" : "Fonte do 6DoF das mãos: MÃOS (câmera)") {
                model.toggleHandSource()
            }
            Button("O controle com bolinhas vale como a mão: " + (p.dotsLeft ? "ESQUERDA" : "DIREITA")) {
                model.prefsV.dotsLeft.toggle(); model.applySettings()
            }
            bar("Largura da TELA do celular-controle: \(Int(p.dotsScreenW)) mm", $model.prefsV.dotsScreenW, 40...120)
            bar("Altura da TELA do celular-controle: \(Int(p.dotsScreenH)) mm", $model.prefsV.dotsScreenH, 80...220)
            Button("Calibrar escala: controle a 40 cm da câmera (agora)") {
                let m = model.calibrateDots()
                handScale = model.handScaleNow
                dotsMsg = m
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if dotsMsg == m { dotsMsg = nil } }
            }
            if let m = dotsMsg { Text(m).font(.footnote).foregroundColor(.orange) }
            Text(p.handSource == 1
                 ? "Bolinhas: " + (model.dotsSeen ? String(format: "vendo as 5 (distância %.0f cm)", model.dotsDepthRaw * model.handScaleNow * 100) : "não vejo as 5 bolinhas")
                 : "No celular-controle: Modo controle > Posição > Bolinhas, e abra o controle. Ele mostra 5 bolinhas coloridas.")
                .font(.system(size: 12)).foregroundColor(Color(red: 214 / 255, green: 180 / 255, blue: 1))
        }
    }

    /// `ExtrasUi.build`: card "3DoF avançado".
    private var extras: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("🧍 3DoF avançado").font(.headline)
            Text("Só valem no 3DoF (no 6DoF a posição é medida de verdade). Cada opção liga e desliga sozinha.").font(.footnote).foregroundColor(.gray)
            Toggle("Inclinar a cabeça anda para o lado", isOn: $leanOn).onChange(of: leanOn) { settings.leanOn = $0 }
            Text("Quanto anda ao inclinar (até 30°): \(Int(leanCm)) cm").font(.footnote).foregroundColor(.gray)
            Slider(value: $leanCm, in: 2...60, step: 1) { e in if !e { settings.leanCm = Int(leanCm) } }
            Toggle("Barômetro: detectar agachar e levantar", isOn: $baroOn).onChange(of: baroOn) { settings.baroOn = $0 }
            Text(String(format: "Sensibilidade do barômetro: %.1f ×", baroGain)).font(.footnote).foregroundColor(.gray)
            Slider(value: $baroGain, in: 0.3...3) { e in if !e { settings.baroGain = baroGain } }
            Text("Dica: fique de pé, recentre (botão Centrar) e então agache. Se descer pouco, aumente a sensibilidade.").font(.footnote).foregroundColor(.gray)
            Toggle("Enviar a inclinação e o barômetro ao SteamVR", isOn: $extrasSteam).onChange(of: extrasSteam) { settings.extrasToSteam = $0 }
            Toggle("StormSaber: cabeça fixa (ignorar o 3DoF)", isOn: $saberFixed).onChange(of: saberFixed) { settings.saberLookFixed = $0 }
            Text("Cabeça fixa deixa a tela do StormSaber parada à sua frente enquanto você joga. Padrão: desligado.").font(.footnote).foregroundColor(.gray)
        }
        .padding(10).background(Color.white.opacity(0.06)).cornerRadius(10)
    }

    private var pageLens: some View {
        VStack(alignment: .leading, spacing: 8) {
            bar("Distância entre os olhos (profundidade 3D): \(Int(model.prefsV.optics.ipdMm)) mm", $model.prefsV.optics.ipdMm, 50...80)
            bar("Distância entre o centro das 2 imagens: \(model.prefsV.optics.sepMm > 0 ? "+" : "")\(Int(model.prefsV.optics.sepMm)) mm", $model.prefsV.optics.sepMm, -20...20)
            bar("Tolerância de clique / estabilização da mão: \(Int(model.prefsV.tolPct))%", $model.prefsV.tolPct, 0...100)
            bar("FOV de cada olho (modo 3D): \(Int(model.prefsV.optics.fovDeg))°", $model.prefsV.optics.fovDeg, 60...120)
            // uma barra só: k2 = 1,6 × k1 (mesma proporção do driver SteamVR)
            bar("Distorção da lente: \(model.prefsV.optics.k1 < 0.005 && model.prefsV.optics.k2 < 0.005 ? "desligada" : String(format: "%.2f", model.prefsV.optics.k1))",
                Binding(get: { model.prefsV.optics.k1 }, set: { k in
                    let p = (k * 100).rounded() / 100
                    model.prefsV.optics.k1 = p; model.prefsV.optics.k2 = p == 0 ? 0 : p * 1.6
                }), 0...0.8, step: 0.01)
        }
    }

    private var pageSpen: some View {
        Text("S Pen: não disponível no iOS").foregroundColor(.gray)
    }

    private var pagePc: some View {
        VStack(alignment: .leading, spacing: 8) {
            head("Modo PC (SteamVR)")
            check("MODO PC (SteamVR): enviar cabeça e mãos ao driver (IP do PC: o da tela inicial)", $model.prefsV.pcMode, save: true)
            Toggle("   Enviar controles Bluetooth (ESP32) ao PC", isOn: $btFwd).onChange(of: btFwd) { on in
                BtForward.preference = on; BtForward.shared.enabled = on; BtForward.shared.host = StormSettings().host
            }
            Toggle("   Enviar a POSIÇÃO das mãos", isOn: $pcPos).onChange(of: pcPos) { settings.sendHandPos = $0 }
            Toggle("   Enviar a PINÇA (vira Trigger no SteamVR)", isOn: $pcPinch).onChange(of: pcPinch) { settings.sendHandPinch = $0 }
        }
    }

    private var pageAdv: some View {
        VStack(alignment: .leading, spacing: 8) {
            bar("Suavização da bolinha da pinça: \(Int(model.prefsV.pinchSmooth * 100))% (0 = cola nos dedos)", $model.prefsV.pinchSmooth, 0...1, step: 0.01)
            VStack(alignment: .leading, spacing: 2) {
                Text("Estabilizar o clique: \(Int(model.prefsV.clickFreezeMs)) ms (ponteiro parado ao apertar o gatilho)")
                Slider(value: $model.prefsV.clickFreezeMs, in: 0...400, step: 1) { e in if !e { model.applySettings() } }
            }
            check("Conteúdo 3D lado a lado (SBS): cada olho vê uma metade da tela", $model.prefsV.sbs, save: true)
            check("Tela cheia: esticar até as bordas (senão mantém a proporção 16:9)", $model.prefsV.fsFill, save: true)
            check("Clique por olhar (botões e teclado, sem controle nem mãos)", $model.prefsV.dwell, save: true)
            check("Controles ESP32/celular: trocar mãos (direita ↔ esquerda)", $model.prefsV.swap, save: true)
            check("Controles: inverter esquerda/direita do apontar", $model.prefsV.invYaw, save: true)
            check("Controles: inverter cima/baixo do apontar", $model.prefsV.invPitch, save: true)
            check("6DoF assistido pelo acelerômetro (menos atraso na posição)", $model.prefsV.imuPos, save: true)
            Text("Botões (iguais no gamepad e nos controles ESP32/celular): B = voltar (fecha o teclado) • X = recarregar (apagar) • Y = centrar (espaço) • Start = liga/desliga o 3D (Enter) • clique do analógico = teclado • A = tecla em foco\n" +
                 "Clique/arrastar: Trigger, R2/L2 ou pinça (polegar+indicador). Dois controles ou duas mãos ao mesmo tempo = dois dedos (zoom). Analógico dos controles e L1/R1 do gamepad rolam a página.\n" +
                 "Teclado virtual: D-pad move o foco, A digita\n" +
                 "Select/Voltar: sair do VR")
                .font(.system(size: 12)).foregroundColor(.gray)
            Button("Previsão de rotação: " + (model.prefsV.predMs <= 0 ? "desligada" : "\(model.prefsV.predMs) ms")) {
                let o = VRPrefs.Values.predOptions
                let i = o.firstIndex { $0 >= model.prefsV.predMs } ?? 0
                model.prefsV.predMs = o[(i + 1) % o.count]; model.applySettings()
            }
            Button("Rastreamento de mãos: no máximo \(handFps) quadros/s (menos = menos calor)") {
                let o = [15, 20, 30, 45, 60]
                let i = o.firstIndex { $0 >= handFps } ?? 0
                handFps = o[(i + 1) % o.count]; settings.handMaxFps = handFps
            }
        }
    }

    // MARK: peças

    private func head(_ t: String) -> some View {
        Text(t).font(.system(size: 15)).foregroundColor(Self.accent).padding(.top, 14).padding(.bottom, 4)
    }

    /// CheckBox: opções da abertura (`save: false`) ou salvas no "vrroom" (`save: true`).
    private func check(_ t: String, _ b: Binding<Bool>, save: Bool = false) -> some View {
        Toggle(t, isOn: b).onChange(of: b.wrappedValue) { _ in if save { model.applySettings() } }
    }

    private func bar(_ label: String, _ b: Binding<Float>, _ r: ClosedRange<Float>, step: Float = 1) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
            Slider(value: b, in: r, step: step) { e in if !e { model.applySettings() } }
        }
    }

    private func scrBar(_ name: String, _ b: Binding<Float>, _ r: ClosedRange<Float>) -> some View {
        bar("\(name): \(Int(b.wrappedValue))°", b, r)
    }
}
