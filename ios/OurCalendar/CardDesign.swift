import SwiftUI

extension Color {
    static let iris = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.72, green: 0.72, blue: 1, alpha: 1)
            : UIColor(red: 0.30, green: 0.28, blue: 0.76, alpha: 1)
    })
    static let irisButton = Color(red: 0.32, green: 0.30, blue: 0.78)
    static let paper = Color(uiColor: .secondarySystemGroupedBackground)
}

// A changing sky for morning, daytime and evening plans.
struct CalendarSky: View {
    let hour: Int
    private var night: Bool { hour >= 18 || hour < 5 }
    private var morning: Bool { hour < 12 }

    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky: [Color] = night ? [Color(red: 0.14, green: 0.14, blue: 0.42), .indigo, .pink.opacity(0.65)]
                : [Color(red: 0.17, green: 0.28, blue: 0.64), morning ? .teal : .blue, morning ? .orange : .cyan]
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: sky), startPoint: .zero, endPoint: CGPoint(x: w, y: h * 1.4)))
            let orb = CGPoint(x: w * 0.83, y: h * 0.39)
            context.fill(Path(ellipseIn: CGRect(x: orb.x - 62, y: orb.y - 62, width: 124, height: 124)),
                         with: .radialGradient(Gradient(colors: [.white.opacity(0.25), .clear]), center: orb, startRadius: 15, endRadius: 62))
            if night {
                for i in 0..<22 {
                    let point = CGPoint(x: w * CGFloat(44 + (i * 37) % 55) / 100, y: h * CGFloat(8 + (i * 31) % 53) / 100)
                    context.fill(Path(ellipseIn: CGRect(origin: point, size: CGSize(width: 2, height: 2))), with: .color(.white.opacity(0.7)))
                }
            }
            let icon = Image(systemName: night ? "moon.fill" : "sun.max.fill")
            context.draw(icon.renderingMode(.template).resizable(), in: CGRect(x: orb.x - 17, y: orb.y - 17, width: 34, height: 34))
            for layer in 0..<3 {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: h))
                for i in 0...100 {
                    let t = CGFloat(i) / 100
                    let height = 0.84 + CGFloat(layer) * 0.08 + 0.065 * sin(t * 10 + CGFloat(layer) * 2) - t * t * 0.18
                    ridge.addLine(to: CGPoint(x: t * w, y: h * height))
                }
                ridge.addLine(to: CGPoint(x: w, y: h))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(Color(red: 0.12, green: 0.14, blue: 0.37).opacity(0.32 + Double(layer) * 0.22)))
            }
        }
        .foregroundStyle(Color(red: 1, green: 0.92, blue: 0.68))
        .accessibilityHidden(true)
    }
}

struct PlanCard: View {
    let start: Date
    let end: Date
    let allDay: Bool
    let title: String
    let location: String
    let suggestion: Suggestion?

    private var last: Date { allDay ? end.addingTimeInterval(-1) : end }
    private var singleDay: Bool { Calendar.current.isDate(start, inSameDayAs: last) }
    private func date(_ value: Date) -> String {
        value.formatted(.dateTime.locale(Locale(identifier: "ja_JP")).month().day().weekday(.wide))
    }
    private func clock(_ value: Date) -> String {
        value.formatted(.dateTime.locale(Locale(identifier: "ja_JP")).hour(.twoDigits(amPM: .omitted)).minute())
    }
    private var interval: String {
        if allDay { return singleDay ? "終日" : "〜 " + date(last) + "  終日" }
        return clock(start) + " – " + (singleDay ? "" : date(last) + " ") + clock(end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text(date(start)).font(.headline)
                Text(interval).font(singleDay ? .system(.title, design: .rounded, weight: .bold) : .headline)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(.leading, 22).padding(.trailing, 75).padding(.top, 22).padding(.bottom, 40)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background {
                CalendarSky(hour: allDay ? 12 : Calendar.current.component(.hour, from: start))
                    .overlay(LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing))
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(title.isEmpty ? "名称未設定" : title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                if !location.isEmpty {
                    Label(location, systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                }
                if let suggestion {
                    Divider().padding(.vertical, 3)
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: "sparkles").foregroundStyle(Color.iris)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(suggestion.reason).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            if suggestion.timeOnly {
                                Text("時間だけの共有がおすすめ").foregroundStyle(Color.iris).font(.caption.bold())
                            }
                        }
                    }
                }
            }.padding(22)
        }
        .background(Color.paper)
        .clipShape(RoundedRectangle(cornerRadius: 26))
        .shadow(color: .indigo.opacity(0.12), radius: 16, y: 8)
    }
}

struct Decisions: View {
    let choose: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            action("共有しない", "arrow.left", "private")
            action("時間だけ", "clock", "busy")
            action("共有する", "arrow.right", "detail")
        }
        .buttonStyle(.plain)
    }

    private func action(_ title: String, _ icon: String, _ mode: String) -> some View {
        Button { choose(mode) } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3.weight(.semibold))
                Text(title).font(.subheadline.bold())
            }
            .foregroundStyle(mode == "detail" ? Color.white : mode == "busy" ? Color.iris : .primary)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(mode == "detail" ? Color.irisButton : mode == "busy" ? Color.iris.opacity(0.11) : Color.paper,
                        in: RoundedRectangle(cornerRadius: 20))
        }
    }
}
