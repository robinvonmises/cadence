import Foundation

/// Erkennt typische Whisper-Halluzinationen.
///
/// Whisper wurde viel mit Untertiteln trainiert. Bekommt es Stille, Rauschen, ein Tastaturklicken
/// oder ein Atmen, „hört“ es gern Floskeln vom Ende eines Videos: „Vielen Dank.“, „Danke schön.“,
/// „Untertitel im Auftrag des ZDF“ usw. Diese Prüfung arbeitet in zwei Stufen:
///
/// 1. Eindeutige Untertitel-/Abspann-Phrasen werden immer verworfen.
/// 2. Kurze Höflichkeitsfloskeln („Vielen Dank.“, „Tschüss.“) werden nur verworfen, wenn sie
///    allein in einem Abschnitt stehen und Whisper sich nicht sicher ist, dass dort wirklich
///    gesprochen wurde. Ein deutlich gesagtes „Vielen Dank“ bleibt also erhalten.
public enum HallucinationFilter {

    /// Was Whisper über einen erkannten Abschnitt meldet.
    public struct Evidence: Sendable {
        /// Wahrscheinlichkeit, dass im Abschnitt gar nicht gesprochen wurde (0…1).
        public var noSpeechProb: Float
        /// Durchschnittliche Log-Wahrscheinlichkeit der Tokens (nahe 0 = sicher, < -1 = unsicher).
        public var avgLogprob: Float
        /// Kompressionsrate des Textes (> 2,4 = verdächtig viele Wiederholungen).
        public var compressionRatio: Float
        /// Sekunden mit anhaltendem Sprachpegel im Audioabschnitt (aus der VAD).
        public var voicedSeconds: Double
        /// Ist das der einzige Text, den Whisper im ganzen Abschnitt erkannt hat?
        public var isOnlySegment: Bool

        public init(noSpeechProb: Float, avgLogprob: Float, compressionRatio: Float,
                    voicedSeconds: Double, isOnlySegment: Bool) {
            self.noSpeechProb = noSpeechProb
            self.avgLogprob = avgLogprob
            self.compressionRatio = compressionRatio
            self.voicedSeconds = voicedSeconds
            self.isOnlySegment = isOnlySegment
        }
    }

    /// Phrasen aus Untertiteln und Abspann – kommen in echten Meetings praktisch nie vor.
    static let alwaysDropped = [
        "untertitel im auftrag", "untertitel der amara", "untertitelung", "untertitel von",
        "vielen dank fürs zuschauen", "vielen dank für's zuschauen", "danke fürs zuschauen",
        "thank you for watching", "thanks for watching", "please subscribe", "abonniert den kanal",
        "copyright", "swr 20", "zdf 20", "ard 20", "wdr 20", "[musik]", "(musik)", "*musik*",
        "[music]", "(music)", "♪"
    ]

    /// Kurze Floskeln, die Whisper bei Stille gern erfindet (normalisiert, ohne Satzzeichen).
    static let fillerPhrases: Set<String> = [
        "vielen dank", "vielen lieben dank", "vielen herzlichen dank", "herzlichen dank",
        "danke", "danke schön", "dankeschön", "danke sehr", "danke dir", "danke euch",
        "vielen dank für ihre aufmerksamkeit", "vielen dank für eure aufmerksamkeit",
        "vielen dank fürs zuhören", "danke fürs zuhören", "vielen dank für die aufmerksamkeit",
        "tschüss", "tschüs", "ciao", "bis bald", "bis zum nächsten mal", "bis dann",
        "auf wiedersehen", "auf wiederhören", "gute nacht", "das wars", "das war's",
        "thank you", "thank you very much", "thanks", "thanks a lot", "bye", "bye bye", "goodbye",
        "you", "amen"
    ]

    /// Text auf Kleinbuchstaben ohne Satzzeichen und doppelte Leerzeichen bringen.
    public static func normalized(_ text: String) -> String {
        let lower = text.lowercased()
        let kept = lower.unicodeScalars.map { scalar -> Character in
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) || scalar == "'" {
                return Character(scalar)
            }
            return " "
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// Ist der Text eine eindeutige Halluzination (unabhängig davon, wie sicher Whisper ist)?
    public static func isAlwaysHallucination(_ text: String) -> Bool {
        let lower = text.lowercased()
        if alwaysDropped.contains(where: { lower.contains($0) }) { return true }
        // Nur Satzzeichen, Zahlen oder Symbole („…“, „-“, „1.“).
        return !lower.contains(where: \.isLetter)
    }

    /// Ist der Text nur eine kurze Floskel wie „Vielen Dank.“?
    public static func isFillerPhrase(_ text: String) -> Bool {
        let normalized = normalized(text)
        if fillerPhrases.contains(normalized) { return true }
        // „Vielen Dank. Vielen Dank.“ – dieselbe Floskel mehrfach hintereinander.
        for phrase in fillerPhrases where normalized.hasPrefix(phrase) {
            let words = phrase.split(separator: " ").count
            let tokens = normalized.split(separator: " ")
            guard tokens.count % words == 0 else { continue }
            let pieces = stride(from: 0, to: tokens.count, by: words).map { tokens[$0..<($0 + words)].joined(separator: " ") }
            if pieces.allSatisfy({ $0 == phrase }) { return true }
        }
        return false
    }

    /// Soll dieser Abschnitt verworfen werden?
    public static func shouldDrop(_ text: String, evidence: Evidence) -> Bool {
        if isAlwaysHallucination(text) { return true }

        // Whisper hält den Abschnitt selbst für Stille.
        if evidence.noSpeechProb > 0.8 { return true }
        if evidence.noSpeechProb > 0.5 && evidence.avgLogprob < -0.7 { return true }
        // Sehr unsicher und dabei ein verdächtig repetitiver Text.
        if evidence.avgLogprob < -1.0 && evidence.compressionRatio > 2.4 { return true }

        if isFillerPhrase(text) {
            // Eine Floskel neben anderem Text ist echte Sprache („Ja, vielen Dank, dann machen wir das so.“
            // wird als ein Abschnitt erkannt; „Vielen Dank.“ als letzter Satz eines Beitrags ebenso).
            guard evidence.isOnlySegment else { return false }
            // Allein stehend nur behalten, wenn klar gesprochen wurde und Whisper sicher ist.
            let confident = evidence.noSpeechProb < 0.15 && evidence.avgLogprob > -0.5 && evidence.voicedSeconds >= 0.4
            return !confident
        }
        return false
    }
}
