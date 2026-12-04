import Foundation

nonisolated enum DocsServiceError: Error {
    case saveFailed(String)
    case loadFailed(String)
    case listFailed(String)
    case deleteFailed(String)
    case voiceEditFailed(String)
    case upgradeRequired(String)
    case uploadFailed(String)
}

/// Wraps api/docs.php's list/load/save/delete actions. `load` collapses
/// any pre-existing multi-page document into one AttributedString (keeping
/// the first page's id as the sole kept id) — a document edited on web
/// before this feature shipped may already have 2+ real `document_pages`
/// rows, and loading only the first would silently truncate real content.
/// `save` always writes back as a single page with `full_sync: true`,
/// which is what performs that collapse server-side the first time a
/// multi-page doc is touched on iOS — an accepted, one-time, stated v1
/// behavior (see plan), not a bug.
final class DocsService {
    private let client: APIClient

    init(client: APIClient = APIClient()) {
        self.client = client
    }

    func list() async throws -> [DocSummary] {
        let response: DocsListResponse = try await client.get(
            .docs,
            queryItems: [URLQueryItem(name: "action", value: "list")],
            authenticated: true
        )
        guard response.success, let docs = response.docs else {
            throw DocsServiceError.listFailed(response.error ?? "Couldn't load your documents.")
        }
        return docs
    }

    /// Falls back to the legacy single `content_html` blob for a doc never
    /// migrated to per-page storage. `keptPageId` is `nil` for that legacy
    /// path (a fresh UUID gets assigned on next save) or the collapse
    /// target id for an already-paginated document. `images` is pulled out
    /// of the combined HTML via `DocHTMLBridge.extractImages` before
    /// parsing — unconditionally, not just when the gallery UI is in use,
    /// since an unextracted `<img>` would otherwise be silently dropped by
    /// `parse()`.
    func load(docId: Int) async throws -> (title: String, text: AttributedString, keptPageId: String?, images: [DocImage]) {
        let response: DocsLoadResponse = try await client.get(
            .docs,
            queryItems: [
                URLQueryItem(name: "action", value: "load"),
                URLQueryItem(name: "id", value: String(docId)),
            ],
            authenticated: true
        )
        guard response.success, let doc = response.doc else {
            throw DocsServiceError.loadFailed(response.error ?? "Couldn't load this document.")
        }

        let combinedHTML: String
        let keptPageId: String?
        if let pages = doc.pages, !pages.isEmpty {
            combinedHTML = pages.map(\.contentHtml).joined()
            keptPageId = pages.first?.id
        } else {
            combinedHTML = doc.contentHtml ?? ""
            keptPageId = nil
        }
        let (remainingHTML, images) = DocHTMLBridge.extractImages(from: combinedHTML)
        return (doc.title, DocHTMLBridge.parse(html: remainingHTML), keptPageId, images)
    }

    /// Always writes back as exactly one page with `full_sync: true`.
    /// Returns the doc's id (new or existing) and whether the server
    /// flagged a resync — a concurrent edit from elsewhere (web, or
    /// another device) landed since this doc was last loaded here, so the
    /// caller should reload and confirm with the user before trusting any
    /// further local edit. `images` are appended onto the rendered HTML
    /// via `DocHTMLBridge.appendImages` — always at the end, since this
    /// editor has no concept of an image's inline position.
    func save(
        docId: Int?,
        title: String,
        text: AttributedString,
        keptPageId: String?,
        images: [DocImage],
        context: String? = nil
    ) async throws -> (docId: Int, pageId: String, resyncNeeded: Bool) {
        let pageId = keptPageId ?? UUID().uuidString
        let html = DocHTMLBridge.appendImages(images, to: DocHTMLBridge.render(text))
        let page = DocPageUpsert(id: pageId, orderKey: 1000, contentHtml: html)
        let request = DocsSaveRequest(
            action: "save",
            docId: docId,
            title: title,
            pages: [page],
            deletedPageIds: [],
            totalPages: 1,
            fullSync: true,
            context: context
        )
        let response: DocsSaveResponse = try await client.post(.docs, body: request, authenticated: true)
        guard response.success, let savedId = response.docId?.intValue else {
            throw DocsServiceError.saveFailed(response.error ?? "Couldn't save this document.")
        }
        return (savedId, pageId, response.resyncNeeded ?? false)
    }

    /// Same copy as web's editErrorMessage() in docs.js, so a failed Voice
    /// Edit reads the same on both platforms — "rephrase / not supported
    /// yet" is distinguishable from "that was on us, retry".
    static func voiceEditMessage(for reason: String?) -> String {
        switch reason {
        case "unsupported":
            return "Voice Edit can't do that yet — try formatting (bold/italic/underline), deleting or replacing specific words, or turning a line into a heading, bullet, or numbered item."
        case "no_instruction":
            return "Didn't catch an instruction — try recording again."
        case "api_error", "parse_error":
            return "Something went wrong on our end — please try again."
        case "not_configured":
            return "Voice editing is unavailable right now — please try again later."
        default:
            return "Couldn't make that change — please try again."
        }
    }

    func delete(docId: Int) async throws {
        let request = DocsDeleteRequest(action: "delete", docId: docId)
        let response: SimpleSuccessResponse = try await client.post(.docs, body: request, authenticated: true)
        guard response.success else {
            throw DocsServiceError.deleteFailed("Couldn't delete this document.")
        }
    }

    /// Sends a spoken instruction + the document's current paragraph
    /// chunks to api/edit.php, which asks Claude to turn it into one or
    /// more structured edit operations. Gated server-side by the
    /// docs_voice_editing plan cap (Voice Pro+) — a 402 there is thrown by
    /// APIClient.send() as APIError.server before the body ever reaches
    /// EditResponse's decoder, so that's caught here, not checked on
    /// `response.upgrade`.
    func requestVoiceEdit(instruction: String, chunks: [EditChunk], context: String? = nil) async throws -> [EditOperation] {
        let request = EditRequest(instruction: instruction, chunks: chunks, context: context)
        do {
            let response: EditResponse = try await client.post(.editDoc, body: request, authenticated: true)
            guard response.success, let operations = response.operations else {
                throw DocsServiceError.voiceEditFailed(Self.voiceEditMessage(for: response.reason))
            }
            return operations
        } catch let APIError.server(status, message) where status == 402 {
            throw DocsServiceError.upgradeRequired(
                message ?? "Voice editing isn't included in your plan. Upgrade to Voice Pro."
            )
        }
    }

    /// Claude-based cleanup for a plain-dictation chunk — corrects mishears
    /// and fixes a word split across the chunk boundary. Always a normal
    /// 200; free-plan/cap-exceeded/failure cases all come back as a
    /// pass-through `refined == transcript`, never a thrown error, so the
    /// caller doesn't need special-case handling the way Voice Edit's 402
    /// does.
    func refine(transcript: String, context: String, prevChunk: String, demoContext: String? = nil) async throws -> RefineResponse {
        let request = RefineRequest(transcript: transcript, context: context, prevChunk: prevChunk, demoContext: demoContext)
        return try await client.post(.refine, body: request, authenticated: true)
    }

    /// Uploads an image to api/upload.php (the same endpoint web's Docs
    /// editor uses for `insertDocImage`), for attaching to the document's
    /// gallery — not for inline placement, which this editor's
    /// AttributedString-based model has no attribute to support.
    func uploadImage(data: Data, fileName: String, mimeType: String) async throws -> DocImage {
        let response: UploadImageResponse = try await client.postMultipart(
            .uploadImage,
            fileFieldName: "image",
            fileName: fileName,
            mimeType: mimeType,
            fileData: data,
            authenticated: true
        )
        guard response.success, let url = response.url else {
            throw DocsServiceError.uploadFailed(response.error ?? "Couldn't upload this image.")
        }
        return DocImage(url: url)
    }
}
