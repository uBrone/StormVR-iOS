import Foundation

/// Padrão das bolinhas BRANCAS do "controle 6DoF com bolinhas" (`DotPattern.kt`): posições (u, v) em fração da tela
/// (0..1, v para baixo), espalhadas e SEM simetria, para o celular do headset reconhecer o padrão mesmo com várias
/// bolinhas escondidas. Usado igual pelo desenho (modo controle) e pela detecção (`DotDetector`): mexer aqui exige os
/// dois celulares com a mesma versão, também entre Android e iPhone.
public enum DotPattern {
    public static let u: [Float] = [0.10, 0.52, 0.91, 0.27, 0.73, 0.12, 0.47, 0.88, 0.31, 0.68, 0.16, 0.57, 0.90, 0.40]
    public static let v: [Float] = [0.07, 0.04, 0.10, 0.21, 0.27, 0.42, 0.50, 0.55, 0.69, 0.76, 0.90, 0.93, 0.88, 0.34]
    public static var n: Int { u.count }
    /// Raio da bolinha em fração da LARGURA da tela.
    public static let radius: Float = 0.034
}
