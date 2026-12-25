import Foundation

public struct PinyinCompositionEngine: Sendable {
    private let entries: [String: [String]] = [
        "a": ["啊", "阿"], "ai": ["爱", "矮"], "an": ["安"], "ba": ["吧", "把", "八"],
        "bei": ["被", "北"], "bu": ["不", "步"], "chi": ["吃"], "de": ["的", "得"],
        "dian": ["电", "点"], "dianhua": ["电话"], "dianying": ["电影"], "dui": ["对"],
        "ge": ["个", "歌"], "hao": ["好", "号"], "he": ["和", "喝"], "hen": ["很"],
        "jia": ["家"], "jian": ["见"], "jin": ["今"], "kan": ["看"], "ke": ["可"],
        "laoshi": ["老师"], "le": ["了"], "li": ["里"], "ma": ["吗", "马"],
        "mei": ["没", "美"], "mingtian": ["明天"], "ni": ["你"], "nimen": ["你们"],
        "pengyou": ["朋友"], "qu": ["去"], "ren": ["人"], "shi": ["是", "时", "事"],
        "shui": ["水"], "shuo": ["说"], "ta": ["他", "她", "它"], "tian": ["天"],
        "wo": ["我"], "women": ["我们"], "xihuan": ["喜欢"], "xue": ["学"],
        "xuexi": ["学习"], "yao": ["要", "药"], "yi": ["一", "以"], "you": ["有", "又"],
        "zai": ["在"], "zenme": ["怎么"], "zhongguo": ["中国"], "zuotian": ["昨天"],
        "zhongwen": ["中文", "汉语"], "zhu": ["住"], "zuo": ["做", "坐"]
    ]

    public init() {}

    public func candidates(for romanization: String, limit: Int = 6) -> [String] {
        let key = Self.normalize(romanization)
        guard !key.isEmpty else { return [] }
        return Array((entries[key] ?? []).prefix(max(0, limit)))
    }

    public func normalizedComposition(_ romanization: String) -> String {
        Self.normalize(romanization)
    }

    private static func normalize(_ romanization: String) -> String {
        romanization
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter && $0.isASCII }
    }
}
