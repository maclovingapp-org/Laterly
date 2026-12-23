import Foundation

/// Decodes HTML character references (`&amp;`, `&#8217;`, `&#x2019;`, `&nbsp;` …) in text and attribute values.
/// The table holds the named references that real pages use; unknown names are left as written.
public enum HTMLEntities {
    public static func decode(_ string: String) -> String {
        guard string.contains("&") else { return string }
        var result = ""
        result.reserveCapacity(string.utf8.count)
        var index = string.startIndex
        while index < string.endIndex {
            let character = string[index]
            guard character == "&" else {
                result.append(character)
                index = string.index(after: index)
                continue
            }
            // Look ahead at most 32 characters for the terminating semicolon (or a reference without one).
            var end = string.index(after: index)
            var name = ""
            var terminated = false
            var steps = 0
            while end < string.endIndex, steps < 32 {
                let c = string[end]
                if c == ";" { terminated = true; break }
                if !(c.isLetter || c.isNumber || c == "#") { break }
                name.append(c)
                end = string.index(after: end)
                steps += 1
            }
            if let decoded = decodeReference(name) {
                result.append(decoded)
                index = terminated ? string.index(after: end) : end
            } else if !terminated, let (decoded, used) = longestLegacyPrefix(name) {
                // Old pages write `&copy 2020` or `&ampx`: browsers accept a few names without the semicolon.
                result.append(decoded)
                index = string.index(string.index(after: index), offsetBy: used)
            } else {
                result.append("&")
                index = string.index(after: index)
            }
        }
        return result
    }

    static func decodeReference(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits, radix: 10)
            }
            guard var code = value else { return nil }
            // Windows-1252 code points that pages send as numeric references.
            if (0x80...0x9F).contains(code), let mapped = windows1252[code] { code = mapped }
            if code == 0 || code > 0x10FFFF || (0xD800...0xDFFF).contains(code) { return "\u{FFFD}" }
            return Unicode.Scalar(code).map { String(Character($0)) }
        }
        return named[name]
    }

    private static func longestLegacyPrefix(_ name: String) -> (String, Int)? {
        for candidate in ["amp", "lt", "gt", "quot", "nbsp", "copy", "reg"] where name.hasPrefix(candidate) {
            if let value = named[candidate] { return (value, candidate.count) }
        }
        return nil
    }

    private static let windows1252: [UInt32: UInt32] = [
        0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
        0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018,
        0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
        0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
    ]

    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "ensp": "\u{2002}", "emsp": "\u{2003}", "thinsp": "\u{2009}", "hairsp": "\u{200A}", "zwnj": "\u{200C}",
        "zwj": "\u{200D}", "lrm": "\u{200E}", "rlm": "\u{200F}", "shy": "\u{00AD}",
        "ndash": "\u{2013}", "mdash": "\u{2014}", "hellip": "\u{2026}", "mldr": "\u{2026}",
        "lsquo": "\u{2018}", "rsquo": "\u{2019}", "sbquo": "\u{201A}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
        "bdquo": "\u{201E}", "laquo": "\u{00AB}", "raquo": "\u{00BB}", "lsaquo": "\u{2039}", "rsaquo": "\u{203A}",
        "prime": "\u{2032}", "Prime": "\u{2033}", "bull": "\u{2022}", "middot": "\u{00B7}", "dagger": "\u{2020}",
        "Dagger": "\u{2021}", "permil": "\u{2030}", "sect": "\u{00A7}", "para": "\u{00B6}", "copy": "\u{00A9}",
        "reg": "\u{00AE}", "trade": "\u{2122}", "deg": "\u{00B0}", "plusmn": "\u{00B1}", "times": "\u{00D7}",
        "divide": "\u{00F7}", "minus": "\u{2212}", "frac12": "\u{00BD}", "frac14": "\u{00BC}", "frac34": "\u{00BE}",
        "frac13": "\u{2153}", "frac23": "\u{2154}", "sup1": "\u{00B9}", "sup2": "\u{00B2}", "sup3": "\u{00B3}",
        "micro": "\u{00B5}", "cent": "\u{00A2}", "pound": "\u{00A3}", "euro": "\u{20AC}", "yen": "\u{00A5}",
        "curren": "\u{00A4}", "iexcl": "\u{00A1}", "iquest": "\u{00BF}", "ordf": "\u{00AA}", "ordm": "\u{00BA}",
        "not": "\u{00AC}", "macr": "\u{00AF}", "acute": "\u{00B4}", "cedil": "\u{00B8}", "uml": "\u{00A8}",
        "brvbar": "\u{00A6}", "larr": "\u{2190}", "rarr": "\u{2192}", "uarr": "\u{2191}", "darr": "\u{2193}",
        "harr": "\u{2194}", "lArr": "\u{21D0}", "rArr": "\u{21D2}", "hArr": "\u{21D4}", "crarr": "\u{21B5}",
        "le": "\u{2264}", "ge": "\u{2265}", "ne": "\u{2260}", "asymp": "\u{2248}", "equiv": "\u{2261}",
        "infin": "\u{221E}", "sum": "\u{2211}", "prod": "\u{220F}", "radic": "\u{221A}", "part": "\u{2202}",
        "int": "\u{222B}", "nabla": "\u{2207}", "isin": "\u{2208}", "notin": "\u{2209}", "cap": "\u{2229}",
        "cup": "\u{222A}", "sub": "\u{2282}", "sup": "\u{2283}", "and": "\u{2227}", "or": "\u{2228}",
        "forall": "\u{2200}", "exist": "\u{2203}", "empty": "\u{2205}", "there4": "\u{2234}", "sim": "\u{223C}",
        "loz": "\u{25CA}", "spades": "\u{2660}", "clubs": "\u{2663}", "hearts": "\u{2665}", "diams": "\u{2666}",
        "check": "\u{2713}", "cross": "\u{2717}", "star": "\u{2606}", "starf": "\u{2605}",
        "Agrave": "À", "Aacute": "Á", "Acirc": "Â", "Atilde": "Ã", "Auml": "Ä", "Aring": "Å", "AElig": "Æ",
        "Ccedil": "Ç", "Egrave": "È", "Eacute": "É", "Ecirc": "Ê", "Euml": "Ë", "Igrave": "Ì", "Iacute": "Í",
        "Icirc": "Î", "Iuml": "Ï", "ETH": "Ð", "Ntilde": "Ñ", "Ograve": "Ò", "Oacute": "Ó", "Ocirc": "Ô",
        "Otilde": "Õ", "Ouml": "Ö", "Oslash": "Ø", "Ugrave": "Ù", "Uacute": "Ú", "Ucirc": "Û", "Uuml": "Ü",
        "Yacute": "Ý", "THORN": "Þ", "szlig": "ß", "agrave": "à", "aacute": "á", "acirc": "â", "atilde": "ã",
        "auml": "ä", "aring": "å", "aelig": "æ", "ccedil": "ç", "egrave": "è", "eacute": "é", "ecirc": "ê",
        "euml": "ë", "igrave": "ì", "iacute": "í", "icirc": "î", "iuml": "ï", "eth": "ð", "ntilde": "ñ",
        "ograve": "ò", "oacute": "ó", "ocirc": "ô", "otilde": "õ", "ouml": "ö", "oslash": "ø", "ugrave": "ù",
        "uacute": "ú", "ucirc": "û", "uuml": "ü", "yacute": "ý", "thorn": "þ", "yuml": "ÿ", "Yuml": "Ÿ",
        "OElig": "Œ", "oelig": "œ", "Scaron": "Š", "scaron": "š", "Zcaron": "Ž", "zcaron": "ž", "fnof": "ƒ",
        "circ": "ˆ", "tilde": "˜", "Alpha": "Α", "Beta": "Β", "Gamma": "Γ", "Delta": "Δ", "Epsilon": "Ε",
        "Zeta": "Ζ", "Eta": "Η", "Theta": "Θ", "Iota": "Ι", "Kappa": "Κ", "Lambda": "Λ", "Mu": "Μ", "Nu": "Ν",
        "Xi": "Ξ", "Omicron": "Ο", "Pi": "Π", "Rho": "Ρ", "Sigma": "Σ", "Tau": "Τ", "Upsilon": "Υ", "Phi": "Φ",
        "Chi": "Χ", "Psi": "Ψ", "Omega": "Ω", "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι", "kappa": "κ", "lambda": "λ",
        "mu": "μ", "nu": "ν", "xi": "ξ", "omicron": "ο", "pi": "π", "rho": "ρ", "sigmaf": "ς", "sigma": "σ",
        "tau": "τ", "upsilon": "υ", "phi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Abreve": "Ă", "abreve": "ă", "Cacute": "Ć", "cacute": "ć", "Ccaron": "Č", "ccaron": "č",
        "Dcaron": "Ď", "dcaron": "ď", "Ecaron": "Ě", "ecaron": "ě", "Lstrok": "Ł", "lstrok": "ł",
        "Nacute": "Ń", "nacute": "ń", "Ncaron": "Ň", "ncaron": "ň", "Rcaron": "Ř", "rcaron": "ř",
        "Sacute": "Ś", "sacute": "ś", "Tcaron": "Ť", "tcaron": "ť", "Uring": "Ů", "uring": "ů",
        "Zacute": "Ź", "zacute": "ź", "Zdot": "Ż", "zdot": "ż", "inodot": "ı", "imath": "ı",
        "colon": ":", "comma": ",", "period": ".", "excl": "!", "quest": "?", "num": "#", "dollar": "$",
        "percnt": "%", "lpar": "(", "rpar": ")", "ast": "*", "plus": "+", "sol": "/", "semi": ";", "equals": "=",
        "lsqb": "[", "rsqb": "]", "lbrack": "[", "rbrack": "]", "bsol": "\\", "lowbar": "_", "grave": "`",
        "lcub": "{", "rcub": "}", "lbrace": "{", "rbrace": "}", "verbar": "|", "vert": "|", "Hat": "^",
        "commat": "@", "NewLine": "\n", "Tab": "\t", "nbhy": "\u{2011}", "dash": "\u{2010}",
    ]
}
