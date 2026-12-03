//  EditorNotices.swift — the editor's failure notice and the diagnostics sheet. Split out of ContentView.swift (2026-12-03).

import SwiftUI
import PhotosUI
import MetalKit
import UIKit
import UniformTypeIdentifiers

extension EditorView {
    // MARK: - helpers

    var failureMessage: String? {
        guard case .failed(let why) = model.state, why != hiddenError else { return nil }
        return why
    }

    func notice(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.labRed)
                Text(why)
                    .font(.footnote)
                    .foregroundStyle(Color.labCream)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    hiddenError = why
                    model.dismissFailure()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            Button {
                showingDiagnostics = true
            } label: {
                Text(String(localized: "查看诊断信息"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.labRed)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.labRed.opacity(0.45), lineWidth: 1)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 300)   // above the deck
    }

    var diagnosticsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "把这段内容发给开发者，可以直接定位引擎侧的问题。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(model.diagnostics)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color.white.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(16)
            }
            .navigationTitle(String(localized: "诊断"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(String(localized: "复制")) {
                        UIPasteboard.general.string = model.diagnostics
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
