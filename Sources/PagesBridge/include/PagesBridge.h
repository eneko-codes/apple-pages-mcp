#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const PagesBridgeErrorDomain;

/// Typed because Swift imports an `NSError **` method as `throws`, which would otherwise
/// flatten "that document is gone" — an ordinary outcome, since a document can be closed by
/// the owner between two calls — into the same channel as a real failure.
typedef NS_ERROR_ENUM(PagesBridgeErrorDomain, PagesBridgeError){
    PagesBridgeErrorPagesNotRunning = 1,
    PagesBridgeErrorNotReachable,
    PagesBridgeErrorDocumentNotFound,
    PagesBridgeErrorTemplateNotFound,
    PagesBridgeErrorCreateRefused,
    PagesBridgeErrorOpenRefused,
    PagesBridgeErrorWriteRefused,
    PagesBridgeErrorNeverSaved,
    /// Pages answered an Apple event with an error, or lost: the permission was refused,
    /// Pages quit or stopped answering.
    PagesBridgeErrorEventFailed,
    /// Pages did not hand back a text it was asked for.
    PagesBridgeErrorTextUnreadable,
    /// `openDocumentAtPath:` waited its whole time without an answer from Pages.
    PagesBridgeErrorNoAnswer,
};

/// In the `userInfo` of `PagesBridgeErrorTemplateNotFound`: every installed template's
/// name, gathered by the same walk that looked for the one asked for.
extern NSString *const PagesBridgeInstalledTemplatesKey;

/// Everything this project sends to Pages, in Objective-C.
///
/// Objective-C rather than Swift, for the same reason as every sibling server: Apple
/// documents exactly one way to create a scriptable object — `classForScriptingClass:`,
/// `alloc`/`initWithProperties:`, then insert it in the container's element array — and
/// that pattern cannot be expressed from Swift. The class that comes back is an
/// `SBPseudoClass`, which does not inherit from `SBObject` and turns every class-level
/// message into an `__NSMessageBuilder`, so a Swift metatype cast against it aborts the
/// process. Underneath is a Swift limitation of long standing: the metadata symbols for
/// Scripting Bridge classes do not exist at link time because the classes are made at
/// runtime (swiftlang/swift#43407, open since 2016).
///
/// In Objective-C none of that arises. A cast to a protocol is a compile-time annotation,
/// the documented creation pattern compiles as written, and no `unsafeBitCast` is needed
/// anywhere. The alternative — driving Pages through `NSAppleScript` — is the one thing
/// Apple's own guide tells you not to do: "You should not use NSAppleScript to execute a
/// script merely to result in sending an Apple event."
///
/// One thing Pages needed that Notes did not: `body text` is declared in Pages' own
/// dictionary as a "rich text" object, not as plain text, so the property's Objective-C
/// type is an opaque `SBObject`, not `NSString`. Reading it as a string needs the same
/// coercion AppleScript's own `as text` performs — a `core`/`getd` Apple event carrying a
/// `keyAERequestedType` parameter of `typeUnicodeText` — sent explicitly via `SBObject`'s
/// public, documented `sendEvent:id:parameters:`. This was verified against the running
/// app before being written here: declaring the property as `NSString *` and just reading
/// it back does **not** coerce it — it returns the rich text object's `SBObject` wrapper.
///
/// Everything crosses back to Swift as Foundation types, so no Scripting Bridge object
/// ever escapes this file. Policy — which documents are refused, whether a template name
/// exists, what counts as "would overwrite", which extension a format needs — stays in
/// Swift, where the tests can reach it.
///
/// Every Apple event is watched: a failed one is an error, never a nil or a zero read as
/// data. Each write checks that its own event succeeded before it reports success.
///
/// Caller strings are passed as typed parameters throughout. There is no script source to
/// splice them into, which is this project's injection guarantee.
@interface PagesBridge : NSObject

/// Whether Pages is running. This server never launches it.
@property (class, readonly) BOOL isPagesRunning;

/// Every currently open document, as `{id, name, path, pageCount, passwordProtected,
/// modified}` — only what the listing shows, since each field is one more Apple event for
/// every document. `path` is omitted (not merely empty) for a document that has never been
/// saved.
///
/// Pages has no library the way Notes has folders: it only knows about documents open in
/// the running app right now.
+ (nullable NSArray<NSDictionary<NSString *, id> *> *)openDocumentsWithError:(NSError **)error;

/// One open document by its Pages-assigned identifier, as `{id, name, path, pageCount,
/// sectionCount, tableCount, imageCount, chartCount, passwordProtected, facingPages,
/// modified, templateName}`, plus `bodyText` when `includingBody` is YES and, when
/// `firstPage` is at least 1, `pageTexts` — one plain text string for each page from
/// `firstPage` to `lastPage` that exists, in document order — and `pagesComplete`.
///
/// Pages are numbered from one and both ends are included; pass 0 and 0 for no page texts.
/// The body and each page are one Apple event each, which is why the caller names the text
/// it wants. Pages are read until the characters read reach `characterBudget` (0 for no
/// budget); `pagesComplete` is NO when that stopped the read before `lastPage` and the
/// document's last page. A text Pages does not hand back fails the call with
/// `PagesBridgeErrorTextUnreadable` rather than reading as empty.
+ (nullable NSDictionary<NSString *, id> *)
    documentWithIdentifier:(NSString *)identifier
             includingBody:(BOOL)includingBody
                  firstPage:(NSInteger)firstPage
                   lastPage:(NSInteger)lastPage
            characterBudget:(NSInteger)characterBudget
                       error:(NSError **)error;

/// Creates a new, unsaved document — optionally from a named template, optionally with an
/// initial plain-text body — and returns it in the same shape as `documentWithIdentifier:`,
/// without its text. A template name Pages does not have fails with
/// `PagesBridgeErrorTemplateNotFound`, carrying `PagesBridgeInstalledTemplatesKey`.
///
/// Pages autosaves a new document into iCloud Drive within seconds of creation, on its own
/// schedule, whether or not this server ever calls `saveDocument`. A document made only to
/// be discarded is not necessarily discarded by closing it without saving — see the
/// server's `CLAUDE.md` and `README.md` for what that means for cleanup.
+ (nullable NSDictionary<NSString *, id> *)
    createDocumentWithTemplateName:(nullable NSString *)templateName
                    initialBodyText:(nullable NSString *)bodyText
                              error:(NSError **)error;

/// Creates a new, unsaved document exactly like `createDocumentWithTemplateName:
/// initialBodyText:error:`, except the body is built from `paragraphs` — one dictionary per
/// paragraph, each `{"text": NSString, "font": NSString, "size": NSNumber, "colorRed":
/// NSNumber, "colorGreen": NSNumber, "colorBlue": NSNumber}` (the three color keys are all
/// present or all absent — absent means "leave Pages' own default color alone"). Font,
/// size and color are the whole of what Pages' dictionary exposes on a paragraph of rich
/// text; deciding what "heading2" or "quote" maps to is `ParagraphStyle`'s job, in Swift,
/// not this file's.
+ (nullable NSDictionary<NSString *, id> *)
    createDocumentWithTemplateName:(nullable NSString *)templateName
                   styledParagraphs:(NSArray<NSDictionary<NSString *, id> *> *)paragraphs
                              error:(NSError **)error;

/// Opens the file at `path` and returns it in the same shape as `documentWithIdentifier:`,
/// without its text.
///
/// If the file is password-protected, Pages shows its own password prompt and does not
/// answer the `open` event until a person at the keyboard answers it or cancels. Nothing in
/// the scripting dictionary foretells that, and no parameter supplies a password. The event
/// waits up to `seconds`; with no answer by then the call fails with
/// `PagesBridgeErrorNoAnswer`, and the prompt stays on screen in Pages.
+ (nullable NSDictionary<NSString *, id> *)openDocumentAtPath:(NSString *)path
                                                  waitingUpTo:(NSInteger)seconds
                                                        error:(NSError **)error;

/// Replaces the whole body text of the open document identified by `identifier` with plain
/// text, which drops whatever formatting the body had, and returns the document with the
/// body Pages then holds as `bodyText` (absent when Pages does not hand it back). Appending
/// is composed by the caller, one seam above this file, where it can be tested.
+ (nullable NSDictionary<NSString *, id> *)
    setBodyText:(NSString *)text
    ofDocumentWithIdentifier:(NSString *)identifier
                        error:(NSError **)error;

/// Replaces the whole body of the open document identified by `identifier` with
/// `paragraphs`, in the same shape as `createDocumentWithTemplateName:styledParagraphs:
/// error:`, and returns it like `setBodyText:`. Whole-document replace only, for the same
/// reason `PageStore.replaceStyledParagraphs` is replace-only — see its doc comment.
+ (nullable NSDictionary<NSString *, id> *)
    setStyledParagraphs:(NSArray<NSDictionary<NSString *, id> *> *)paragraphs
    ofDocumentWithIdentifier:(NSString *)identifier
                        error:(NSError **)error;

/// Saves the open document to `path` (the Pages native format) and returns it without its
/// text, `path` being the file Pages holds it in afterwards. When `path` is nil the
/// document is saved to whatever path it already has; a document that has never been saved
/// and is given no path fails with `PagesBridgeErrorNeverSaved`. Whether a file landed is
/// the caller's check: `saveIn:as:` can report success while writing nothing.
+ (nullable NSDictionary<NSString *, id> *)
    saveDocumentWithIdentifier:(NSString *)identifier
                            toPath:(nullable NSString *)path
                             error:(NSError **)error;

/// Closes the open document, discarding unsaved changes when `saving` is `NO`. Returns the
/// document's own record, without its text, as it was immediately before closing, so the
/// caller can describe what disappeared. Closing `saving:YES` on a document with no path is
/// refused before any event is sent — Pages would otherwise show its own save panel and
/// block.
+ (nullable NSDictionary<NSString *, id> *)
    closeDocumentWithIdentifier:(NSString *)identifier
                          saving:(BOOL)saving
                           error:(NSError **)error;

/// Exports the open document to `path` in `format`, one of "pdf", "word", "epub", "rtf",
/// "plain_text" or "pages09". `path` must end in the extension that format expects, which
/// the caller checks (`ExportFormat.fileExtension`). Whether a file landed is the caller's
/// check too: `exportTo:as:` can report success while writing nothing.
+ (BOOL)exportDocumentWithIdentifier:(NSString *)identifier
                              toPath:(NSString *)path
                              format:(NSString *)format
                               error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
