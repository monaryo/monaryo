import SwiftUI

/// Çıkış anketinin alt sayfası (sözleşme 7.1, SDK 1.5.0): soru, her seçenek için bir düğme ve "Geç".
/// Sayfa açılınca ekran okuyucunun odağı soruya gelir; sağdan sola dillerde düzen aynalanır.
struct PaywallExitSurveyView: View {
    let survey: PaywallExitSurveyPresentation
    let onAnswer: (String) -> Void
    let onSkip: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @AccessibilityFocusState private var questionFocused: Bool

    var body: some View {
        let palette = colorScheme == .dark ? survey.palette.dark : survey.palette.light
        let shape = RoundedRectangle(cornerRadius: survey.cornerRadius, style: .continuous)
        ScrollView {
            VStack(spacing: 12) {
                Text(survey.question)
                    .font(.title3.bold())
                    .foregroundColor(Color(palette.text))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($questionFocused)
                ForEach(survey.options) { option in
                    Button {
                        onAnswer(option.id)
                    } label: {
                        Text(option.label)
                            .font(.body.weight(.medium))
                            .foregroundColor(Color(palette.text))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color(palette.surface))
                            .clipShape(shape)
                            .overlay(shape.stroke(Color(palette.border), lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button(survey.skip) {
                    onSkip()
                }
                .font(.footnote.weight(.semibold))
                .foregroundColor(Color(palette.secondaryText))
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .background(Color(palette.background).ignoresSafeArea())
        .environment(\.layoutDirection, survey.isRightToLeft ? .rightToLeft : .leftToRight)
        .environment(\.locale, survey.locale)
        .modifier(PaywallSurveyDetents())
        .onAppear {
            // Sayfa geçişi bitmeden verilen odak ekran okuyucuda kaybolur.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { questionFocused = true }
        }
    }
}

/// iOS 16 ve sonrasında sayfa yarım yükseklikte açılır; eski sürümlerde tam sayfadır.
private struct PaywallSurveyDetents: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 16.0, *) {
            content.presentationDetents([.medium, .large])
        } else {
            content
        }
        #else
        content.frame(minWidth: 360, minHeight: 320)
        #endif
    }
}
