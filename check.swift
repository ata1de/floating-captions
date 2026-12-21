import Translation
import Speech
@main struct Probe {
 static func main() async throws {
 let en = Locale.Language(identifier:"en-US"), pt = Locale.Language(identifier:"pt-BR")
 let status = await LanguageAvailability().status(from:en,to:pt)
 print(status)
 print("Speech:",SFSpeechRecognizer(locale:Locale(identifier:"en-US"))?.supportsOnDeviceRecognition as Any)
 if status == .installed { print(try await TranslationSession(installedSource:en,target:pt).translate("Can you see my screen?").targetText) }
 }
}
