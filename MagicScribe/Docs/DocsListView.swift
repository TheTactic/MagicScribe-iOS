import SwiftUI

nonisolated enum DocEditorTarget: Hashable {
    case new
    case existing(Int)
}

struct DocsListView: View {
    let onSignOut: () -> Void

    @Environment(StoreKitManager.self) private var storeKit
    @State private var docs: [DocSummary] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var docPendingDelete: DocSummary?
    @State private var isRestoringPurchases = false
    @State private var restoreMessage: String?
    @State private var isShowingDeleteAccount = false
    @State private var isShowingAIConsent = false
    @AppStorage(AIDataConsent.storageKey) private var hasAIConsent = false

    private let docsService = DocsService()

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && docs.isEmpty {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if docs.isEmpty {
                    emptyState
                } else {
                    List {
                        ForEach(docs) { doc in
                            NavigationLink(value: DocEditorTarget.existing(doc.id)) {
                                row(for: doc)
                            }
                        }
                        .onDelete { indexSet in
                            if let index = indexSet.first {
                                docPendingDelete = docs[index]
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("My Docs")
            .navigationDestination(for: DocEditorTarget.self) { target in
                switch target {
                case .new:
                    DocsEditorView(docId: nil, onSaved: { Task { await loadDocs() } })
                case .existing(let id):
                    DocsEditorView(docId: id, onSaved: { Task { await loadDocs() } })
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: DocEditorTarget.new) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New Document")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button("Restore Purchases") { Task { await restorePurchases() } }
                            .disabled(isRestoringPurchases)
                        Button("AI Data Sharing") { isShowingAIConsent = true }
                        Button("Sign Out", role: .destructive, action: onSignOut)
                        Button("Delete Account", role: .destructive) {
                            isShowingDeleteAccount = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More options")
                }
            }
            .alert(
                "Restore Purchases",
                isPresented: Binding(get: { restoreMessage != nil }, set: { if !$0 { restoreMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(restoreMessage ?? "")
            }
            .alert(
                "Delete this document?",
                isPresented: Binding(
                    get: { docPendingDelete != nil },
                    set: { if !$0 { docPendingDelete = nil } }
                ),
                presenting: docPendingDelete
            ) { doc in
                Button("Delete", role: .destructive) {
                    Task { await delete(doc) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { doc in
                Text("\"\(doc.title)\" will be permanently deleted.")
            }
            .sheet(isPresented: $isShowingDeleteAccount) {
                DeleteAccountView(onDeleted: onSignOut)
            }
            .sheet(isPresented: $isShowingAIConsent) {
                AIDataConsentView(
                    isAlreadyAllowed: hasAIConsent,
                    onAllow: {
                        hasAIConsent = true
                        isShowingAIConsent = false
                    },
                    onDecline: {
                        hasAIConsent = false
                        isShowingAIConsent = false
                    }
                )
            }
            .task { await loadDocs() }
            .refreshable { await loadDocs() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.magicBlue.opacity(0.6))
            Text("No documents yet")
                .font(.headline)
                .foregroundStyle(Color.magicNavy)
            Text("Dictate your first document to get started.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            NavigationLink(value: DocEditorTarget.new) {
                Label("New Document", systemImage: "plus.square.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.magicBlueButton)
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private func row(for doc: DocSummary) -> some View {
        HStack {
            Image(systemName: "doc.text.fill")
                .foregroundStyle(Color.magicBlue)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(doc.title)
                    .font(.headline)
                    .foregroundStyle(Color.magicNavy)
                Text(updatedText(for: doc))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    /// "Today, 3:36 PM" / "Yesterday, 9:02 AM" / "Nov 24, 2026" — falls
    /// back to the raw server string only if the server didn't send a
    /// timestamp.
    private func updatedText(for doc: DocSummary) -> String {
        guard let date = doc.updatedDate else { return doc.updatedAt }
        let calendar = Calendar.current
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) {
            return "Today, \(time)"
        } else if calendar.isDateInYesterday(date) {
            return "Yesterday, \(time)"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func loadDocs() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            docs = try await docsService.list()
        } catch let DocsServiceError.listFailed(message) {
            errorMessage = message
        } catch let APIError.server(_, message) {
            errorMessage = message ?? "Something went wrong — please try again."
        } catch APIError.unauthorized {
            errorMessage = "Not signed in — please log in again."
        } catch {
            errorMessage = "Couldn't reach the server — check your connection and try again."
        }
    }

    /// Self-serve resync for a signed-in user whose access ever looks
    /// stale — not just a reinstall convenience. See
    /// `StoreKitManager.restorePurchases()`'s own doc comment for why this
    /// is also the manual workaround for the background renewal-listener
    /// gap (a renewal transaction only updates local StoreKit state, never
    /// the server, unless something re-runs this verify path).
    private func restorePurchases() async {
        isRestoringPurchases = true
        defer { isRestoringPurchases = false }
        do {
            let found = try await storeKit.restorePurchases()
            restoreMessage = found
                ? "Your purchase has been restored."
                : "No previous purchase found for this account."
        } catch let StoreKitManagerError.serverVerificationFailed(message) {
            restoreMessage = message
        } catch {
            restoreMessage = "Couldn't restore purchases — check your connection and try again."
        }
    }

    private func delete(_ doc: DocSummary) async {
        docPendingDelete = nil
        do {
            try await docsService.delete(docId: doc.id)
            docs.removeAll { $0.id == doc.id }
        } catch {
            errorMessage = "Couldn't delete \"\(doc.title)\" — try again."
        }
    }
}

#Preview {
    DocsListView(onSignOut: {})
        .environment(StoreKitManager())
}
