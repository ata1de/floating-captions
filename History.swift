import SwiftUI

private struct Bubble: View, Equatable {
    let entry: Message
    let pending: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:6) {
                Image(systemName:entry.mine ? "mic.fill" : "speaker.wave.2.fill")
                Text(entry.mine ? "Você" : "Áudio do Mac").fontWeight(.semibold)
                Text(entry.time.formatted(date:.omitted,time:.standard)).monospacedDigit().foregroundStyle(.secondary)
            }.font(.caption)
            Text(entry.original).foregroundStyle(.secondary)
            if !entry.translation.isEmpty {
                Text(entry.translation).font(.system(size:16,weight:.medium))
            } else if pending {
                Text("Traduzindo…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled).padding(.horizontal,15).padding(.vertical,12)
        .background(entry.mine ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.10),in:RoundedRectangle(cornerRadius:17))
        .contextMenu {
            Button("Copiar fala e tradução") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString([entry.original,entry.translation].joined(separator:"\n"),forType:.string)
            }
        }
        .padding(entry.mine ? .leading : .trailing,36)
        .frame(maxWidth:.infinity,alignment:entry.mine ? .trailing : .leading)
    }
}

struct History: View {
    @ObservedObject var model: Captions
    @State private var selected: Conversation?
    @State private var archived = Transcript()
    @State private var query = ""
    @State private var follow = true
    @State private var confirm = false
    @State private var loading = false
    @State private var sidebar = true
    private var session: Conversation { selected ?? model.latest }
    private var live: Bool { session == model.latest }

    private func select(_ item: Conversation) {
        query = ""
        selected = item == model.latest ? nil : item
        follow = selected == nil
        loading = selected != nil
        archived = Transcript()
        guard let store = model.archive, loading else { return }
        Task {
            do {
                let value = try await Task.detached { try Transcript(store.load(item)) }.value
                guard selected == item else { return }
                archived = value
            } catch { model.storageError = error.localizedDescription }
            if selected == item { loading = false }
        }
    }

    private var conversations: some View {
        VStack(alignment:.leading,spacing:12) {
            Toggle("Traduzir ao vivo",isOn:$model.translateLive)
                .toggleStyle(.switch).controlSize(.small)
                .help("Traduz apenas as próximas falas para português.")
            Divider()
            Text("CONVERSAS").font(.caption.bold()).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing:5) {
                    ForEach(model.sessions) { item in
                        Button { select(item) } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(item == model.sessions.first && model.running ? "● Ao vivo" : item.date.formatted(.dateTime.day().month(.wide).year()))
                                    .fontWeight(.medium)
                                Text(item.date.formatted(date:.omitted,time:.standard) + (item.ended.map { " – " + $0.formatted(date:.omitted,time:.standard) } ?? "")).font(.caption).foregroundStyle(.secondary)
                            }.padding(10).frame(maxWidth:.infinity,alignment:.leading)
                             .background(item == session ? Color.accentColor.opacity(0.16) : .clear,in:RoundedRectangle(cornerRadius:10))
                             .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Label("Salvo neste Mac",systemImage:"internaldrive").font(.caption).foregroundStyle(.secondary)
                .opacity(model.storageError.isEmpty ? 1 : 0)
        }.padding(12).frame(width:192).background(.bar)
    }

    var body: some View {
        HStack(spacing:0) {
            if sidebar { conversations; Divider() }
            VStack(spacing:0) {
                HStack {
                    Button { sidebar.toggle() } label: { Image(systemName:"sidebar.left") }.help("Conversas")
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Buscar em inglês ou português",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") } }
                    Button(role:.destructive) { confirm = true } label: { Image(systemName:"trash") }
                        .disabled(live && (model.running || model.sessions.isEmpty)).help("Apagar esta sessão")
                }.buttonStyle(.plain).padding()
                Divider()
                if !model.storageError.isEmpty {
                    Text("Falha no histórico local · " + model.storageError).foregroundStyle(.red).padding(8)
                }
                if loading { Spacer(); ProgressView(); Spacer() }
                else { timeline(live ? model.log : archived).id(session.id) }
                Divider()
                HStack {
                    if !live {
                        Button(model.running ? "Voltar ao vivo" : "Mais recente") { select(model.latest) }
                    } else {
                        Toggle("Minha voz",isOn:$model.includeMic).toggleStyle(.switch).disabled(model.running)
                            .help("O microfone pode captar sua voz mesmo com a chamada no mudo.")
                    }
                    Spacer()
                    Button(model.running ? "Parar" : "Iniciar") { model.toggle() }.buttonStyle(.borderedProminent)
                }.padding(.horizontal).padding(.top,10)
                Text(model.status).font(.caption).foregroundStyle(.secondary).padding(.vertical,8)
            }
        }.frame(minWidth:570,minHeight:380)
        .onChange(of:model.latest.id) { select(model.latest) }
        .alert("Apagar esta conversa do Mac?",isPresented:$confirm) {
            Button("Cancelar",role:.cancel) {}
            Button("Apagar",role:.destructive) { model.delete(session); select(model.latest) }
        } message: { Text("As falas e traduções desta sessão serão removidas do histórico.") }
    }

    private func timeline(_ transcript: Transcript) -> some View {
        let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let ids = search.isEmpty ? transcript.order : transcript.order.filter {
            let row = transcript.messages[$0]
            return row.original.localizedStandardContains(search) || row.translation.localizedStandardContains(search)
        }
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:12) {
                    ForEach(ids,id:\.self) { i in
                        Bubble(entry:transcript.messages[i],pending:live && model.translating.contains(i)).equatable()
                    }
                    Color.clear.frame(height:1).id("end")
                }.padding(16)
            }
            .overlay {
                if ids.isEmpty {
                    ContentUnavailableView(search.isEmpty ? "Sua conversa" : "Nenhuma fala encontrada",
                        systemImage:search.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass",
                        description:Text(search.isEmpty ? "Inicie as legendas para ver o áudio do Mac. Ative Minha voz para incluir seu microfone." : "Tente outra palavra em qualquer idioma."))
                }
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { follow = false }
            }
            .onScrollGeometryChange(for:Bool.self) { geo in
                geo.contentSize.height - geo.visibleRect.maxY < 12
            } action: { _, bottom in
                if bottom && live && search.isEmpty { follow = true }
            }
            .task(id:live && follow && search.isEmpty ? model.revision : -1) {
                guard follow && live && search.isEmpty else { return }
                await Task.yield()
                if !Task.isCancelled { proxy.scrollTo("end",anchor:.bottom) }
            }
            .safeAreaInset(edge:.bottom) {
                if !search.isEmpty {
                    Button("Limpar busca · \(ids.count) resultados") { query = ""; follow = live }.padding(6)
                } else if live && !follow {
                    Button("Ir ao fim ↓") { follow = true; proxy.scrollTo("end",anchor:.bottom) }
                        .buttonStyle(.borderedProminent).padding(6)
                }
            }
        }
    }
}
