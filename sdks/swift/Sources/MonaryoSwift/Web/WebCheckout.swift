import Foundation
import StoreKit
#if canImport(SafariServices) && canImport(UIKit) && !os(watchOS) && !os(tvOS)
import SafariServices
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Uygulamadan web ödemesi ayarı (sözleşme 3.11.7). Geliştirici konsolda açar ve mağaza ülkelerini seçer; liste boşsa her
/// ülkede açıktır. Mağaza kurallarına uyum kararı geliştiricinindir.
public struct WebCheckoutInApp: Sendable, Hashable, Codable {
    public let enabled: Bool
    /// İki harfli mağaza ülkeleri (ISO 3166-1 alfa-2).
    public let countries: [String]

    public init(enabled: Bool, countries: [String]) {
        self.enabled = enabled
        self.countries = countries
    }
}

/// Web ödeme sayfasını uygulama içinde gösterir ve kullanıcının kapatmasını bildirir.
@MainActor
final class WebCheckoutPresenter: NSObject {
    private var onClose: (() -> Void)?
    #if canImport(SafariServices) && canImport(UIKit) && !os(watchOS) && !os(tvOS)
    private var controller: SFSafariViewController?
    #endif

    /// Sayfayı açar; açılamazsa `false`. iOS'ta `SFSafariViewController`, macOS'ta varsayılan tarayıcı kullanılır (macOS'ta
    /// kapanış bilinmez; SDK durumu sorarak bekler).
    func present(_ url: URL, onClose: @escaping () -> Void) -> Bool {
        self.onClose = onClose
        #if canImport(SafariServices) && canImport(UIKit) && !os(watchOS) && !os(tvOS)
        guard let scene = SystemStoreUI.activeScene(),
              var top = (scene.keyWindow ?? scene.windows.first { !$0.isHidden })?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        let safari = SFSafariViewController(url: url)
        safari.delegate = self
        safari.dismissButtonStyle = .close
        controller = safari
        top.present(safari, animated: true)
        return true
        #elseif canImport(AppKit)
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }

    /// Ödeme tamamlanınca sayfayı kapatır; kapanış bildirimi gönderilmez.
    func dismiss() {
        onClose = nil
        #if canImport(SafariServices) && canImport(UIKit) && !os(watchOS) && !os(tvOS)
        controller?.dismiss(animated: true)
        controller = nil
        #endif
    }
}

#if canImport(SafariServices) && canImport(UIKit) && !os(watchOS) && !os(tvOS)
extension WebCheckoutPresenter: SFSafariViewControllerDelegate {
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        Task { @MainActor in
            self.controller = nil
            let close = self.onClose
            self.onClose = nil
            close?()
        }
    }
}
#endif

/// App Store mağaza ülkesi (alfa-3; sunucu alfa-2'ye çevirir). StoreKit bilmiyorsa `nil`.
enum StorefrontCountry {
    static func current() async -> String? {
        await Storefront.current?.countryCode
    }

    /// Ayara göre bu mağaza ülkesinde web ödemesi sunulur mu: liste boşsa her ülkede; değilse alfa-2 ya da alfa-3 eşleşmesi.
    static func allows(_ setting: WebCheckoutInApp?, country: String?) -> Bool {
        guard let setting, setting.enabled else { return false }
        if setting.countries.isEmpty { return true }
        guard let country = country?.uppercased(), !country.isEmpty else { return false }
        let alpha2 = country.count == 3 ? alpha3To2[country] : country
        return alpha2.map { setting.countries.contains($0) } ?? false
    }

    /// App Store'un sattığı bölgelerin alfa-3 → alfa-2 karşılığı.
    static let alpha3To2: [String: String] = {
        let pairs = "AFGAF ALBAL DZADZ AGOAO AIAAI ATGAG ARGAR ARMAM AUSAU AUTAT AZEAZ BHSBS BHRBH BRBBB BLRBY BELBE BLZBZ BENBJ BMUBM BTNBT BOLBO BIHBA BWABW BRABR VGBVG BRNBN BGRBG BFABF KHMKH CMRCM CANCA CPVCV CYMKY TCDTD CHLCL CHNCN COLCO CODCD COGCG CRICR CIVCI HRVHR CYPCY CZECZ DNKDK DMADM DOMDO ECUEC EGYEG SLVSV ESTEE SWZSZ FJIFJ FINFI FRAFR GABGA GMBGM GEOGE DEUDE GHAGH GRCGR GRDGD GTMGT GNBGW GUYGY HNDHN HKGHK HUNHU ISLIS INDIN IDNID IRQIQ IRLIE ISRIL ITAIT JAMJM JPNJP JORJO KAZKZ KENKE KORKR XKSXK KWTKW KGZKG LAOLA LVALV LBNLB LBRLR LBYLY LTULT LUXLU MACMO MDGMG MWIMW MYSMY MDVMV MLIML MLTMT MRTMR MUSMU MEXMX FSMFM MDAMD MNGMN MNEME MSRMS MARMA MOZMZ MMRMM NAMNA NRUNR NPLNP NLDNL NZLNZ NICNI NERNE NGANG MKDMK NORNO OMNOM PAKPK PLWPW PANPA PNGPG PRYPY PERPE PHLPH POLPL PRTPT QATQA ROURO RUSRU RWARW STPST SAUSA SENSN SRBRS SYCSC SLESL SGPSG SVKSK SVNSI SLBSB ZAFZA ESPES LKALK KNAKN LCALC VCTVC SURSR SWESE CHECH TWNTW TJKTJ TZATZ THATH TONTO TTOTT TUNTN TURTR TKMTM TCATC UGAUG UKRUA AREAE GBRGB USAUS URYUY UZBUZ VUTVU VENVE VNMVN YEMYE ZMBZM ZWEZW"
        return Dictionary(uniqueKeysWithValues: pairs.split(separator: " ").map { (String($0.prefix(3)), String($0.suffix(2))) })
    }()
}

/// Sayfanın kapandığını iş parçacığı güvenli biçimde taşır.
final class CloseSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false

    func fire() {
        lock.lock()
        fired = true
        lock.unlock()
    }

    var isFired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fired
    }
}
