import SwiftUI
import Translation
import Carbon

class Overlay: NSPanel {
    override var canBecomeKey: Bool { true }
    func camera() {
        guard let frame = (screen ?? NSScreen.main)?.visibleFrame else { return }
        setFrameTopLeftPoint(.init(x: frame.midX - self.frame.width/2, y: frame.maxY - 8))
    }
    private var dragOffset: NSPoint?

    override func sendEvent(_ event: NSEvent) {
        let point = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            dragOffset = nil
            // Leave the outer edge to AppKit and the toolbar to its controls.
            let interior = NSRect(origin:.zero, size:frame.size).insetBy(dx:8, dy:8)
            if interior.contains(point) && (point.y < frame.height - 40 || point.x < 42) {
                dragOffset = point
                return
            }
        case .leftMouseDragged:
            if let offset = dragOffset {
                let pointer = convertPoint(toScreen:point)
                setFrameOrigin(NSPoint(x:pointer.x - offset.x, y:pointer.y - offset.y))
                return
            }
        case .leftMouseUp:
            if dragOffset != nil {
                dragOffset = nil
                if !frameAutosaveName.isEmpty { saveFrame(usingName:frameAutosaveName) }
                return
            }
        default: break
        }
        super.sendEvent(event)
    }
}

struct Panel: View {
    @ObservedObject var model: Captions
    @AppStorage("opacity") var opacity = 0.45
    @AppStorage("size") var size = 22.0
    @State var hover = false
    @Environment(\.accessibilityReduceTransparency) var opaque
    let history: () -> Void
    let camera: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .frame(width:20,height:22)
                    .help("Arraste aqui ou pelo texto para mover a janela")
                    .foregroundStyle(model.running ? Color.mint : Color.white)
                if hover || !model.running {
                    Button(model.running ? "Parar" : "Iniciar") { model.toggle() }
                        .fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Button { model.translateLive.toggle() } label: {
                        Text(model.translateLive ? "PT" : "EN").font(.caption.bold())
                            .foregroundStyle(model.translateLive ? Color.mint : Color.white)
                    }.help(model.translateLive ? "Desativar tradução ao vivo" : "Traduzir ao vivo para português")
                    Image(systemName: "circle.lefthalf.filled")
                    Slider(value: $opacity, in: 0.12...0.95).frame(maxWidth: 86).help("Opacidade do fundo")
                    Button { size = max(16,size-2) } label: { Image(systemName:"textformat.size.smaller") }
                    Button { size = min(34,size+2) } label: { Image(systemName:"textformat.size.larger") }
                    Button(action:history) { Image(systemName:"bubble.left.and.bubble.right") }.help("Histórico da conversa")
                    Button(action: camera) { Image(systemName:"scope") }.help("Perto da câmera")
                    Button { NSApp.terminate(nil) } label: { Image(systemName:"xmark") }.help("Encerrar")
                } else {
                    Text(model.status).font(.caption)
                }
            }
            .buttonStyle(.plain).font(.system(size:13)).frame(height:24)
            Spacer(minLength: 0)
            if model.source.isEmpty {
                Text(model.status).font(.system(size:16, weight:.medium)).lineLimit(3).minimumScaleFactor(0.7)
                if !model.running {
                    Text("Reproduza uma fala em inglês e clique em Iniciar.").font(.callout).opacity(0.86)
                }
            } else {
                Text(model.source).font(.system(size:model.showsTranslation ? size*0.77 : size)).opacity(model.showsTranslation ? 0.9 : 1)
                if model.showsTranslation {
                Text(model.target.isEmpty ? (model.running ? "Traduzindo…" : model.status) : model.target)
                    .font(.system(size:size,weight:.medium))
                }
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.65)
        .foregroundStyle(.white).shadow(color:.black.opacity(0.85),radius:2,y:1)
        .padding(.horizontal,18).padding(.top,10).padding(.bottom,14)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(RoundedRectangle(cornerRadius:20).fill(Color(white:0.135).opacity(opaque ? 1 : opacity)))
        .overlay(RoundedRectangle(cornerRadius:20).strokeBorder(.white.opacity(0.23)))
        .environment(\.colorScheme,.dark)
        .onHover { hover = $0 }
        .translationTask(model.config) { session in await model.run(session) }
    }
}

@main @MainActor
final class App: NSObject, NSApplicationDelegate {
    let model = Captions()
    var window: Overlay!
    var chat: NSWindow?
    let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    var key: EventHotKeyRef?
    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let w = Overlay(contentRect:NSRect(x:0,y:0,width:540,height:160),
                        styleMask:[.borderless,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
        window = w
        w.backgroundColor = .clear
        w.isOpaque = false
        w.level = .floating
        w.hidesOnDeactivate = false
        w.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        w.minSize = NSSize(width:355,height:145)
        let view = NSHostingView(rootView:Panel(model:model,history:{ [weak self] in self?.history() },camera:{ [weak w] in w?.camera() }))
        view.sizingOptions = []
        w.contentView = view
        if !CommandLine.arguments.contains("--smoke-test") {
            let restored = w.setFrameUsingName("CaptionsPosition")
            if !restored || !NSScreen.screens.contains(where: { $0.visibleFrame.intersection(w.frame).width >= 80 && $0.visibleFrame.intersection(w.frame).height >= 44 }) {
                w.center()
            }
            w.setFrameAutosaveName("CaptionsPosition")
        }
        w.orderFrontRegardless()
        if CommandLine.arguments.contains("--smoke-test") {
            w.setFrame(NSRect(x:100,y:100,width:470,height:180),display:true)
            w.camera()
            precondition(w.isVisible && w.frame.width == 470 && w.frame.height == 180)
            precondition(w.level == .floating && !w.isOpaque)
            func mouse(_ type: NSEvent.EventType, _ point: NSPoint) {
                w.sendEvent(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
                    windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!)
            }
            for start in [NSPoint(x:28,y:158),NSPoint(x:230,y:70)] {
                let origin = w.frame.origin
                mouse(.leftMouseDown,start)
                mouse(.leftMouseDragged,NSPoint(x:start.x+45,y:start.y-80))
                mouse(.leftMouseUp,start)
                precondition(w.frame.origin == NSPoint(x:origin.x+45,y:origin.y-80))
            }
            print("Drag OK")
            model.translateLive = false
            model.toggle()
            precondition(model.running && model.sessions.count == 1 && model.config == nil)
            model.update("Can you",mine:false)
            model.update("Yes.",mine:true)
            model.update("Can you hear me? Hello.",mine:false)
            precondition(model.log.messages.map(\.original) == ["Can you hear me?", "Yes.", "Hello."])
            history()
            precondition(chat?.isVisible == true)
            chat?.close()
            history()
            precondition(model.log.messages.count == 3 && chat?.isVisible == true)
            let first = model.sessions[0]
            precondition(model.translating.isEmpty && !model.showsTranslation)
            model.toggle()
            precondition(!model.running && model.latest.ended != nil)
            model.translateLive = true
            model.toggle()
            precondition(model.sessions.count == 2 && model.latest != first && model.log.messages.isEmpty)
            model.update("Next session.",mine:true)
            precondition(model.translating == [0])
            model.applyTranslation("Próxima sessão.",original:"Next session.",index:0,epoch:model.translationEpoch)
            model.translateLive = false
            model.update("English only.",mine:false)
            model.translateLive = true
            precondition(model.translating.isEmpty && model.latest != first)
            model.update("Late.",mine:false)
            precondition(model.translating == [2])
            let oldEpoch = model.translationEpoch
            model.toggle()
            model.applyTranslation("Atrasada.",original:"Late.",index:2,epoch:oldEpoch)
            model.archive?.flush()
            let storedSessions = try! model.archive!.sessions()
            precondition(storedSessions.count == 2 && storedSessions.allSatisfy { $0.ended != nil })
            let saved = try! model.archive!.load(first)
            precondition(saved.count == 3 && saved[1].mine)
            let latest = try! model.archive!.load(model.sessions[0])
            precondition(latest.map(\.original) == ["Next session.","English only.","Late."] && latest.map(\.translation) == ["Próxima sessão.","",""])
            model.delete(first)
            precondition(model.sessions.count == 1 && model.storageError.isEmpty)
            print("Panel, history and session isolation OK")
            NSApp.terminate(nil)
            return
        }
        item.button?.image = NSImage(systemSymbolName:"captions.bubble",accessibilityDescription:"Floating Captions")
        let menu = NSMenu()
        for (label,action) in [("Histórico da conversa",#selector(history)),("Iniciar ou parar   ⌥⇧L",#selector(toggle)),("Trazer para a câmera",#selector(center)),("Encerrar",#selector(quit))] {
            menu.addItem(withTitle:label,action:action,keyEquivalent:"").target = self
        }
        item.menu = menu
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _,_,_ in
            DispatchQueue.main.async { (NSApp.delegate as? App)?.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_L),UInt32(optionKey | shiftKey),EventHotKeyID(signature:0x46434150,id:1),GetApplicationEventTarget(),0,&key)
        if CommandLine.arguments.contains("--history") { history() }
        if CommandLine.arguments.contains("--start") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if !self.model.running { self.toggle() }
            }
        }
    }

    @objc func history() {
        if chat == nil {
            let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:760,height:610),
                                 styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            panel.title = "Histórico da conversa"
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView:History(model:model))
            panel.center()
            chat = panel
        }
        NSApp.activate(ignoringOtherApps:true)
        chat?.makeKeyAndOrderFront(nil)
    }

    @objc func toggle() { window.orderFrontRegardless(); model.toggle() }
    @objc func center() { window.camera(); window.orderFrontRegardless() }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { model.stop(""); model.archive?.flush() }
}
