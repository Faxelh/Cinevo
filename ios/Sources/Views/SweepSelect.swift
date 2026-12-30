import SwiftUI
import UIKit

/// Sélection en glissant le doigt, comme dans l'app Photos : à l'horizontale pour commencer, puis dans tous les sens.
/// Les vignettes ne mesurent rien pendant le défilement : leur place n'est lue que lorsque le doigt glisse.
final class Sweep: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    private var active = false
    private var order: () -> [String] = { [] }
    private var read: () -> Set<String> = { [] }
    private var write: (Set<String>) -> Void = { _ in }

    private let marks = NSHashTable<SweepMarkView>.weakObjects()
    private weak var scroll: UIScrollView?
    private var pan: UIPanGestureRecognizer?
    private var range: SweepRange?
    private var ids: [String] = []
    private var places: [String: Int] = [:]
    private var first = 0
    private var last = -1
    private var link: CADisplayLink?
    private let feedback = UISelectionFeedbackGenerator()

    func update(active: Bool, order: @escaping () -> [String], ids: Binding<Set<String>>) {
        self.active = active
        self.order = order
        read = { ids.wrappedValue }
        write = { ids.wrappedValue = $0 }
        pan?.isEnabled = active
    }

    fileprivate func add(_ mark: SweepMarkView) {
        marks.add(mark)
        var parent = mark.superview
        while let view = parent, !(view is UIScrollView) { parent = view.superview }
        guard let found = parent as? UIScrollView, found !== scroll else { return }
        if let pan { scroll?.removeGestureRecognizer(pan) }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(moved))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.isEnabled = active
        found.addGestureRecognizer(pan)
        scroll = found
        self.pan = pan
    }

    /// L'élément sous le doigt, sinon le plus proche (`reach` points au plus).
    private func nearest(_ point: CGPoint, reach: CGFloat = .infinity) -> String? {
        guard let window = scroll?.window else { return nil }
        var best: (id: String, gap: CGFloat)?
        for mark in marks.allObjects where mark.window === window {
            let frame = mark.convert(mark.bounds, to: window)
            guard frame.width > 1, frame.height > 1 else { continue }
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX), dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            let gap = dx + dy * 4                       // d'abord la bonne rangée
            if gap < (best?.gap ?? .infinity) { best = (mark.id, gap) }
        }
        guard let best, best.gap <= reach else { return nil }
        return best.id
    }

    @objc private func moved(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            ids = order()
            places = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let point = pan.location(in: nil), start = pan.translation(in: nil)
            guard let id = nearest(CGPoint(x: point.x - start.x, y: point.y - start.y)), let place = places[id] else { return }
            range = SweepRange(before: read(), first: id)
            first = place
            last = -1
            feedback.prepare()
            follow()
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        case .changed:
            follow()
        default:
            range = nil
            link?.invalidate()
            link = nil
        }
    }

    private func follow() {
        guard let pan, let range, let id = nearest(pan.location(in: nil)), let place = places[id], place != last else { return }
        last = place
        write(range.result(Array(ids[min(first, place)...max(first, place)])))
        feedback.selectionChanged()
    }

    /// Doigt près du haut ou du bas : la liste défile toute seule et la sélection continue.
    @objc private func tick(_ link: CADisplayLink) {
        guard let scroll, let pan, range != nil else { return }
        let inset = scroll.adjustedContentInset, y = pan.location(in: nil).y
        let frame = scroll.convert(scroll.bounds, to: nil)
        let pull = SweepRange.pull(y, top: frame.minY + inset.top, bottom: frame.maxY - inset.bottom, zone: 90)
        guard pull != 0 else { return }
        let low = -inset.top, high = max(low, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        let target = min(high, max(low, scroll.contentOffset.y + pull * 900 * (link.targetTimestamp - link.timestamp)))
        guard target != scroll.contentOffset.y else { return }
        scroll.contentOffset.y = target
        follow()
    }

    // MARK: Entente avec le défilement et le balayage des lignes

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard active, let pan = gesture as? UIPanGestureRecognizer else { return false }
        let speed = pan.velocity(in: nil)
        return abs(speed.x) > abs(speed.y) && nearest(pan.location(in: nil), reach: 30) != nil
    }

    /// Le défilement attend de savoir si l'on glisse à l'horizontale ; le retour par le bord de l'écran garde la priorité.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        active && other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
    }

    deinit { link?.invalidate() }
}

/// Repère invisible posé derrière chaque élément.
struct SweepMark: UIViewRepresentable {
    let id: String
    let sweep: Sweep

    func makeUIView(context: Context) -> SweepMarkView {
        let view = SweepMarkView()
        view.isUserInteractionEnabled = false
        view.sweep = sweep
        view.id = id
        return view
    }

    func updateUIView(_ view: SweepMarkView, context: Context) { view.id = id }
}

final class SweepMarkView: UIView {
    var id = ""
    weak var sweep: Sweep?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { sweep?.add(self) }
    }
}

extension View {
    /// Sur la liste ou la grille : `order` donne les éléments dans l'ordre affiché.
    func sweep(_ sweep: Sweep, active: Bool, ids: Binding<Set<String>>, order: @escaping () -> [String]) -> some View {
        sweep.update(active: active, order: order, ids: ids)
        return self
    }

    /// Sur chaque élément. Hors sélection, rien n'est ajouté.
    func sweepItem(_ id: String, _ sweep: Sweep, active: Bool) -> some View {
        background { if active { SweepMark(id: id, sweep: sweep) } }
    }
}
