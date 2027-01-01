//  PhotoTile.swift — one photo on the wall (`PhotoGrid`): its picture, and the signs over it at the sizes that have room for them.

import Photos
import SwiftUI
import UIKit

/// What a tile shows of its photo.
struct TileFace: Equatable {
    /// The library's own small picture, or a photo of the system's to ask Photos for.
    enum Picture: Equatable {
        case kept(UIImage), asset(PHAsset)

        static func == (a: Picture, b: Picture) -> Bool {
            switch (a, b) {
            case (.kept(let a), .kept(let b)): a === b
            case (.asset(let a), .asset(let b)): a === b || (a.localIdentifier == b.localIdentifier && a.modificationDate == b.modificationDate)
            default: false
            }
        }
    }

    let picture: Picture
    /// Along the foot: the amber dot, symbols, HDR, the film's short name.
    var edited = false
    var signs: [String] = []
    var hdr = false
    var name = ""
    var favorite = false
    /// 星级, 0 for none.
    var rating = 0
    var developing = false
    /// The copied recipe is this photo's.
    var source = false
    /// While photos are being selected: whether this one is.
    var selected: Bool?
}

final class PhotoTile: UIImageView {
    /// `turn`: `WallLattice.Spot`'s; not 0 only while the wall comes to rest from a side.
    struct Key: Hashable { let columns, photo: Int; var turn = 0 }

    weak var wall: PhotoGridController?
    var key = Key(columns: 0, photo: 0)
    private(set) var face: TileFace?
    /// Its side at rest: its picture, its ring and its corners are made for it.
    private var side: CGFloat = 0
    /// The picture this tile still waits for, and what stops the requests for it and for a sharper one.
    var wanted: TileFace.Picture?
    var loading: (() -> Void)?
    /// When its picture came: what is under it shows until it has faded in.
    private(set) var came = CFTimeInterval.infinity
    /// The last layout that had a place for it, and which.
    var pass = 0
    var place = CGRect.null { didSet { if place != oldValue, !place.isNull { frame = place } } }
    var strength: CGFloat = 1 { didSet { if strength != oldValue { alpha = strength } } }
    /// Of what stands on the picture.
    var signs: CGFloat = 1 { didSet { if signs != oldValue { for part in subviews { part.alpha = signs } } } }

    private var shade: UIImageView?, foot: UILabel?, heart: UIImageView?, veil: UIView?, spinner: UIActivityIndicatorView?
    private var ring: UIImageView?, badge: UILabel?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        layer.cornerCurve = .continuous
        accessibilityIgnoresInvertColors = true
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - what it shows

    /// The editor's picture, in its place until its own has the look it was left with.
    var cover: UIView? {
        didSet {
            working()
            guard let gone = oldValue, gone !== cover else { return }
            UIView.animate(withDuration: 0.25) { gone.alpha = 0 } completion: { _ in gone.removeFromSuperview() }
        }
    }

    /// Fades in where there was nothing.
    func take(_ picture: UIImage) {
        if cover != nil { return borrow(picture) }
        guard image == nil else { return sharpen(picture) }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Self.fade
        layer.add(fade, forKey: "picture")
        came = CACurrentMediaTime()
        image = picture
    }

    /// Another tile's picture of the same photo, until its own comes.
    func borrow(_ picture: UIImage) { image = picture; came = 0; cover = nil }

    private static let fade = 0.15
    /// Nothing under it shows any more.
    var solid: Bool { image != nil && CACurrentMediaTime() - came > Self.fade }

    func clear() {
        loading?()
        cover?.removeFromSuperview()
        cover = nil
        (loading, wanted, face, image, came, place) = (nil, nil, nil, nil, .infinity, .null)
        layer.removeAllAnimations()
        isHidden = true
    }

    func show(_ f: TileFace, side: CGFloat) {
        if f.picture != face?.picture { loading?(); loading = nil; wanted = f.picture }
        let small = side < 40
        (face, self.side) = (f, side)
        layer.cornerRadius = small ? 0 : 4
        layer.borderWidth = f.selected == true ? small ? 1 : 2 : small ? 0 : 1
        layer.borderColor = (f.selected == true ? Self.amber : Self.rim).cgColor

        let words = foot(f)
        part(\.shade, words != nil || f.favorite, 1) { UIImageView(image: Self.shadeImage) }
        part(\.foot, words != nil, 2) {
            let label = UILabel()
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            return label
        }?.attributedText = words
        part(\.heart, f.favorite, 3) {
            let view = UIImageView(image: Self.heartImage)
            view.tintColor = .white
            view.layer.shadowOpacity = 0.5
            view.layer.shadowRadius = 2
            view.layer.shadowOffset = .zero
            return view
        }
        working()
        part(\.ring, f.selected != nil, 6) { UIImageView() }?.image = Self.ring(f.selected == true, min(22, side * 0.4))
        part(\.badge, f.source, 7) {
            let label = UILabel()
            label.backgroundColor = .black.withAlphaComponent(0.42)
            label.textAlignment = .center
            label.clipsToBounds = true
            label.layer.borderWidth = 1
            label.layer.borderColor = UIColor.white.withAlphaComponent(0.13).cgColor
            return label
        }?.attributedText = f.source ? line([symbol("doc.on.doc.fill"), text(String(localized: "配方来源"), .semibold, 0.82)]) : nil
        setNeedsLayout()
    }

    /// Being developed in the background: a soft mark, the wall stays usable. None on a tile that shows its new look already (`cover`):
    /// it went dark and came up again.
    private func working() {
        let developing = face?.developing == true && cover == nil
        part(\.veil, developing || face?.selected == true, 4) { UIView() }?
            .backgroundColor = developing ? .black.withAlphaComponent(0.3) : Self.amber.withAlphaComponent(0.1)
        part(\.spinner, developing, 5) {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.color = UIColor(Color.labCream)
            return spinner
        }?.startAnimating()
        if !developing { spinner?.stopAnimating() }
    }

    /// One of its parts, made the first time it is wanted.
    @discardableResult
    private func part<V: UIView>(_ path: ReferenceWritableKeyPath<PhotoTile, V?>, _ on: Bool, _ z: CGFloat, _ make: () -> V) -> V? {
        if on, self[keyPath: path] == nil {
            let view = make()
            view.layer.zPosition = z
            view.alpha = signs
            addSubview(view)
            self[keyPath: path] = view
        }
        self[keyPath: path]?.isHidden = !on
        return on ? self[keyPath: path] : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let dark = min(b.height, 150)       // of a photo one a row only the foot
        shade?.frame = CGRect(x: 0, y: b.maxY - dark, width: b.width, height: dark)
        veil?.frame = b
        spinner?.center = CGPoint(x: b.midX, y: b.midY)
        let words = foot?.isHidden == false ? foot?.intrinsicContentSize ?? .zero : .zero
        // Beside the words, or over them where those want the whole row.
        let beside = b.width - 14 - 15, over = face?.favorite == true && words.width > beside
        if let heart {
            let s = heart.intrinsicContentSize
            heart.frame = CGRect(x: b.maxX - 7 - s.width, y: b.maxY - 7 - s.height - (over ? words.height + 2 : 0), width: s.width, height: s.height)
        }
        foot?.frame = CGRect(x: 7, y: b.maxY - 7 - words.height, width: max(face?.favorite == true && !over ? beside : b.width - 14, 0), height: words.height)
        if let ring {
            let d = min(22, side * 0.4), gap = d * 0.27
            ring.frame = CGRect(x: b.maxX - gap - d - 3, y: gap - 3, width: d + 6, height: d + 6)     // the shadow is part of the picture
        }
        if let badge, !badge.isHidden {
            let s = badge.intrinsicContentSize, h = max(s.height + 6, 19)
            badge.frame = CGRect(x: 6, y: 6, width: min(s.width + 12, b.width - 12), height: h)
            badge.layer.cornerRadius = h / 2
        }
    }

    // MARK: - its words and signs

    private func foot(_ f: TileFace) -> NSAttributedString? {
        var pieces: [NSAttributedString] = []
        if f.edited { pieces.append(Self.dot(font(.bold).capHeight)) }
        pieces += f.signs.map(symbol)
        if f.rating > 0 {
            pieces.append(NSAttributedString(string: "★\(f.rating)", attributes: [.font: font(.heavy), .foregroundColor: Self.amber]))
        }
        if f.hdr { pieces.append(NSAttributedString(string: "HDR", attributes: [.font: font(.heavy), .foregroundColor: Self.amber])) }
        if !f.name.isEmpty { pieces.append(text(f.name, .semibold, 0.92)) }
        return pieces.isEmpty ? nil : line(pieces)
    }

    private func line(_ pieces: [NSAttributedString]) -> NSAttributedString {
        let line = NSMutableAttributedString()
        for piece in pieces {
            if line.length > 0 { line.append(NSAttributedString(string: " ", attributes: [.font: font(.bold)])) }
            line.append(piece)
        }
        return line
    }

    private func font(_ weight: UIFont.Weight) -> UIFont { .systemFont(ofSize: Self.size(traitCollection.preferredContentSizeCategory), weight: weight) }

    /// Kept, as the symbols are: thirty tiles made in one frame of a pinch asked for these a hundred times.
    private static var sizes: [UIContentSizeCategory: CGFloat] = [:], symbols: [String: UIImage] = [:]

    private static func size(_ type: UIContentSizeCategory) -> CGFloat {
        if let known = sizes[type] { return known }
        // Inside a tile that can be 40 pt wide the words grow only so far.
        let size = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: UITraitCollection(preferredContentSizeCategory: min(type, .extraLarge))).pointSize
        sizes[type] = size
        return size
    }

    private func text(_ words: String, _ weight: UIFont.Weight, _ alpha: CGFloat) -> NSAttributedString {
        NSAttributedString(string: words, attributes: [.font: font(weight), .foregroundColor: UIColor.white.withAlphaComponent(alpha)])
    }

    private func symbol(_ name: String) -> NSAttributedString {
        let font = font(.bold), key = "\(name) \(font.pointSize)"
        let image = Self.symbols[key] ?? UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))?
            .withTintColor(.white.withAlphaComponent(0.8), renderingMode: .alwaysOriginal) ?? UIImage()
        Self.symbols[key] = image
        return NSAttributedString(attachment: NSTextAttachment(image: image))
    }

    private static func dot(_ cap: CGFloat) -> NSAttributedString {
        let dot = NSTextAttachment(image: dotImage)
        dot.bounds = CGRect(x: 0, y: (cap - 4) / 2, width: 4, height: 4)
        return NSAttributedString(attachment: dot)
    }

    private static let amber = UIColor(Color.labRed), rim = UIColor.white.withAlphaComponent(0.055)
    private static let heartImage = UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
    private static let dotImage = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in
        amber.withAlphaComponent(0.92).setFill()
        UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: 4, height: 4)).fill()
    }

    /// Dark towards the foot, for what stands there.
    private static let shadeImage = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 64)).image { c in
        let colors = [UIColor.clear.cgColor, UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.62).cgColor] as CFArray
        guard let g = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 0.5, 1]) else { return }
        c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 64), options: [])
    }

    private static var rings: [String: UIImage] = [:]
    private static func ring(_ on: Bool, _ d: CGFloat) -> UIImage {
        let name = "\(on) \(d)"
        if let made = rings[name] { return made }
        let made = UIGraphicsImageRenderer(size: CGSize(width: d + 6, height: d + 6)).image { c in
            let circle = CGRect(x: 3, y: 3, width: d, height: d)
            c.cgContext.saveGState()
            c.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.28).cgColor)
            (on ? amber : .black.withAlphaComponent(0.28)).setFill()
            UIBezierPath(ovalIn: circle).fill()
            c.cgContext.restoreGState()
            if on {
                let check = UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: d * 0.45, weight: .bold))?
                    .withTintColor(.black, renderingMode: .alwaysOriginal)
                if let s = check?.size { check?.draw(at: CGPoint(x: circle.midX - s.width / 2, y: circle.midY - s.height / 2)) }
            } else {
                UIColor.white.withAlphaComponent(0.72).setStroke()
                let line = UIBezierPath(ovalIn: circle.insetBy(dx: 0.75, dy: 0.75))
                line.lineWidth = 1.5
                line.stroke()
            }
        }
        rings[name] = made
        return made
    }

    // MARK: - VoiceOver, asked for only when it is on

    override var accessibilityLabel: String? { get { wall?.words(key.photo).label } set {} }
    override var accessibilityValue: String? { get { wall?.words(key.photo).value } set {} }
    override var accessibilityTraits: UIAccessibilityTraits {
        get { face?.selected == true ? [.button, .selected, .supportsZoom] : [.button, .supportsZoom] }
        set {}
    }
    override func accessibilityActivate() -> Bool { wall?.activate(key.photo); return wall != nil }
    override func accessibilityZoomIn(at point: CGPoint) -> Bool { wall?.zoom(-1, at: center) ?? false }
    override func accessibilityZoomOut(at point: CGPoint) -> Bool { wall?.zoom(1, at: center) ?? false }
    /// The long press's menu.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            func flat(_ elements: [UIMenuElement]) -> [UIAction] {
                elements.flatMap { e in (e as? UIAction).map { [$0] } ?? flat((e as? UIMenu)?.children ?? []) }
            }
            return flat(wall?.menu(key.photo)?.children ?? []).map { action in
                UIAccessibilityCustomAction(name: action.title) { _ in action.performWithSender(nil, target: nil); return true }
            }
        }
        set {}
    }
}
