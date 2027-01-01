//  CameraMode.swift — the two cameras: the phone's (点一下就拍) and the film camera worked by hand (`Roll/`). The question which
//  one, asked when the camera is opened until the answer is to be kept, and the row that changes over on both pages.

import SwiftUI

/// What the wall's shutter button opens.
enum CameraMode: String {
    case ask = "", phone, film
    static let key = "SpektraLab.cameraMode"
}

/// 普通相机 · 胶片相机 (· 视频), as Camera's mode row: the one in use in amber on a light capsule.
struct CameraModeRow: View {
    let items: [(title: String, on: Bool, pick: () -> Void)]
    var vertical = false

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        layout {
            ForEach(items, id: \.title) { item in
                Button { if !item.on { item.pick() } } label: {
                    Text(item.title)
                        .font(.system(.footnote, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(item.on ? Color.labRed : Color.labCream.opacity(0.85))
                        .padding(.horizontal, vertical ? 8 : 14)
                        .frame(minHeight: 30)
                        .background(Color.white.opacity(item.on ? 0.16 : 0), in: Capsule())
                        .padding(.vertical, 7).contentShape(Rectangle()).padding(.vertical, -7)       // 44 to the finger
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 17))
        .fixedSize()
    }
}

/// Which camera? Over the wall, before either is opened.
struct CameraChoice: View {
    /// The mode, and whether it is to be opened at once from now on.
    let pick: (CameraMode, Bool) -> Void
    let cancel: () -> Void
    @State private var keep = true
    @Environment(\.labWindowSize) private var window

    var body: some View {
        let wide = window.width > window.height
        // All of it in sight on a small phone too: the switch is on, and says so before the choice is made.
        let tall = min(168, max(window.width, window.height) * 0.17)
        ZStack {
            Color.black.opacity(0.94).ignoresSafeArea().onTapGesture(perform: cancel).accessibilityHidden(true)
            ScrollView {
                VStack(spacing: 18) {
                    Text(String(localized: "用哪台相机？")).font(.system(.title2, weight: .bold)).foregroundStyle(Color.labCream)
                        .accessibilityAddTraits(.isHeader)
                    let row = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 14))
                    row {
                        card(tall, String(localized: "普通相机"), String(localized: "点一下就拍，取景时就看到胶片颜色，拍完马上能看")) {
                            // The wall's own shutter button, large.
                            ZStack {
                                Circle().strokeBorder(Color.labCream.opacity(0.9), lineWidth: 4)
                                Circle().fill(Color.labRed).padding(10)
                                Image(systemName: "camera.fill").resizable().scaledToFit().frame(width: tall * 0.24).foregroundStyle(Color.labInk)
                            }
                            .frame(width: tall * 0.62, height: tall * 0.62)
                        } run: { pick(.phone, keep) }
                        card(tall, String(localized: "胶片相机"), String(localized: "自己装胶卷、过片、测光、对焦，拍完一卷取出来才看得到照片")) {
                            Image("RollCamera").resizable().scaledToFill()
                        } run: { pick(.film, keep) }
                    }
                    Toggle(isOn: $keep) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "记住选择，下次不再问")).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Color.labCream)
                            Text(String(localized: "拍照页上随时可以换，设置 › 相机里也能改")).font(.system(.caption)).foregroundStyle(Color.labDim)
                        }
                    }
                    .tint(Color.labRed)
                    .padding(.horizontal, 4)
                    Button(String(localized: "取消"), action: cancel)
                        .font(.system(.body)).foregroundStyle(Color.labDim).frame(minWidth: 88, minHeight: 44).buttonStyle(.plain)
                }
                .padding(20)
                .frame(maxWidth: wide ? 760 : 460)
                .frame(maxWidth: .infinity, minHeight: window.height * 0.86)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, cancel)
    }

    private func card(_ tall: CGFloat, _ title: String, _ detail: String, @ViewBuilder picture: () -> some View, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 0) {
                picture().frame(maxWidth: .infinity).frame(height: tall).background(Color.black).clipped()
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(.headline)).foregroundStyle(Color.labCream)
                    Text(detail).font(.system(.footnote)).foregroundStyle(Color.labDim).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color(white: 0.12))
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.16)))
            .contentShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}
