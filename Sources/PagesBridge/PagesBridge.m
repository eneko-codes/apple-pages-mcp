#import "PagesBridge.h"

#import <AppKit/AppKit.h>
#import <ScriptingBridge/ScriptingBridge.h>

// Hand-declared bindings for Pages, covering only the members this server sends.
//
// `sdef "/Applications/Pages Creator Studio.app" | sdp -fh` generates the real header;
// declaring the handful of members actually used is smaller and auditable. Every selector
// here was checked against that generated header and against the running app — confirm
// before adding one:
//
//     sdef "/Applications/Pages Creator Studio.app" | sdp -fh --basename Check
//     grep 'bodyText\|passwordProtected' Check.h
//
// Scripting Bridge camel-cases dictionary names: `password protected` becomes
// `passwordProtected`, `document body` becomes `documentBody`. `id` stays `id` and is
// generated as a method rather than a property, because it collides with the Objective-C
// type name.
//
// `bodyText`, and its equivalent on `page`, is declared `id` rather than
// `NSString *`. Pages' own dictionary types `body text` as a "rich text" object, and the
// generated header agrees — `sdp` emits `RichText *`, not `NSString *`. Declaring the
// property as `NSString *` here does not change that: it still comes back as an opaque
// `SBObject` wrapping the rich text, verified against the running app. Getting the text
// out needs the same coercion AppleScript's own `as text` performs, sent explicitly with
// `sendEvent:id:parameters:` — see `plainText:` below. Setting has no such trouble: `set
// bodyText = someNSString` is accepted directly, because AppleScript's `set` coerces a
// plain string into rich text on the way in.
//
// The window's `selection` and the document's own `selection` are deliberately absent:
// reading whatever the owner has selected on screen is not this server's business.

@protocol PagesTemplate <NSObject>
- (NSString *)id;
@property (copy, readonly) NSString *name;
@end

@protocol PagesPage <NSObject>
@property (copy, readonly) id bodyText;
@end

/// One paragraph of rich text. Font, size and color are the entire scriptable surface —
/// verified against the running app, including the surprising part: setting them works
/// directly on the indexed specifier `richText.paragraphs[i]` with no `.get` resolution
/// first. That is the opposite of `documentWithIdentifier:ofApplication:`'s lesson, not a
/// contradiction of it — `.get` on a paragraph eagerly coerces to its own plain-text
/// `NSString` (also verified live), so calling it here would hand back a string with no
/// `font`/`size`/`color` properties at all, and setting one would crash the same way the
/// unresolved document specifier did before that fix, just further down the stack.
@protocol PagesRichTextParagraph <NSObject>
@property (copy) NSString *font;
@property double size;
@property (copy) NSColor *color;
@end

/// `document.bodyText`'s type once you need to reach into it — declared separately from
/// the `id` used elsewhere for `bodyText` because Swift-side coercion (`plainText:`) and
/// paragraph access are different operations needing different static types on the same
/// underlying Apple-event value.
@protocol PagesRichText <NSObject>
@property (readonly) SBElementArray<id<PagesRichTextParagraph>> *paragraphs;
@end

@protocol PagesDocument <NSObject>
- (NSString *)id;
@property (copy, readonly) NSString *name;
@property (copy, readonly) NSURL *file;
@property (readonly) BOOL modified;
@property (readonly) BOOL passwordProtected;
@property (readonly) BOOL documentBody;
@property (readonly) BOOL facingPages;
@property (copy, readonly) id<PagesTemplate> documentTemplate;
@property (copy) id bodyText;
@property (readonly) SBElementArray<id<PagesPage>> *pages;
@property (readonly) SBElementArray *sections;
@property (readonly) SBElementArray *tables;
@property (readonly) SBElementArray *images;
@property (readonly) SBElementArray *charts;
- (void)closeSaving:(OSType)saving savingIn:(nullable NSURL *)savingIn;
- (void)saveIn:(nullable NSURL *)path as:(OSType)format;
- (void)exportTo:(NSURL *)path as:(OSType)format withProperties:(nullable NSDictionary *)properties;
@end

@protocol PagesApplication <NSObject>
@property (readonly) SBElementArray<id<PagesDocument>> *documents;
@property (readonly) SBElementArray<id<PagesTemplate>> *templates;
- (id)open:(id)x;
@end

NSString *const PagesBridgeErrorDomain = @"codes.eneko.apple-pages-mcp";
NSString *const PagesBridgeInstalledTemplatesKey = @"installedTemplates";
static NSString *const PagesBundleIdentifier = @"com.apple.Pages";

// Four-character codes from Pages' own scripting dictionary. Declared here rather than
// imported from a generated header, matching every other enum this project hand-declares —
// see the file comment above for how to re-verify one.
static const OSType PagesSaveOptionsNo = 'no  ';
static const OSType PagesSaveableFormatPages = 'Pgff';
static const OSType PagesExportFormatEPUB = 'Pepu';
static const OSType PagesExportFormatPlainText = 'Ptxf';
static const OSType PagesExportFormatPDF = 'Ppdf';
static const OSType PagesExportFormatWord = 'Pwrd';
static const OSType PagesExportFormatPages09 = 'PPag';
static const OSType PagesExportFormatRTF = 'Prtf';

/// The time each Apple event may take. 30 seconds is long enough for a real export or save
/// and short enough that a stuck event fails with a clear error well inside the call's
/// deadline, instead of waiting out Pages' own default (measured at ~120s).
static const NSInteger PagesEventTimeoutSeconds = 30;

/// Keeps the failures of Apple events, one observer per call.
///
/// Scripting Bridge raises an exception for a failed event unless a delegate takes it, and
/// what the delegate returns becomes the event's result: nil here, so a failed event
/// evaluates to nil, NO or zero, and every caller has to check the observer rather than
/// trust the value. `lastError` is the most recent failure, for a caller that asks about
/// one event; it clears it before sending. `lostError` is the first that means Pages itself
/// could not be driven — the permission was refused, Pages quit or stopped answering — and
/// every call checks it before it returns, so such a failure is never read as data.
@interface PagesBridgeEventObserver : NSObject <SBApplicationDelegate>
@property (nonatomic, strong, nullable) NSError *lastError;
@property (nonatomic, strong, nullable) NSError *lostError;
@end

@implementation PagesBridgeEventObserver
- (id)eventDidFail:(const AppleEvent *)event withError:(NSError *)error {
    self.lastError = error;
    NSInteger code = [PagesBridgeEventObserver codeOf:error];
    BOOL lost = code == errAEEventNotPermitted || code == errAEEventWouldRequireUserConsent
                || code == procNotFound || code == connectionInvalid || code == errAETimeout;
    if (lost && !self.lostError) self.lostError = error;
    return nil;
}

/// The Apple Event Manager's own number, which Scripting Bridge puts in `ErrorNumber`.
+ (NSInteger)codeOf:(NSError *)error {
    NSNumber *number = error.userInfo[@"ErrorNumber"];
    return number ? number.integerValue : error.code;
}
@end

@implementation PagesBridge

#pragma mark - Plumbing

+ (BOOL)isPagesRunning {
    return [NSRunningApplication
               runningApplicationsWithBundleIdentifier:PagesBundleIdentifier].count > 0;
}

+ (NSError *)errorWithCode:(PagesBridgeError)code message:(NSString *)message {
    return [NSError errorWithDomain:PagesBridgeErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// The application object, reporting to `observer`, or nil with `error` set. Casting to the
/// protocol is a compile-time annotation in Objective-C: no runtime check, no metadata
/// symbol, and so none of the trouble the same line causes in Swift.
+ (nullable SBApplication<PagesApplication> *)applicationObservedBy:(PagesBridgeEventObserver *)observer
                                                              error:(NSError **)error {
    if (!self.isPagesRunning) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorPagesNotRunning
                                 message:@"Pages is not running."];
        }
        return nil;
    }
    SBApplication *application =
        [SBApplication applicationWithBundleIdentifier:PagesBundleIdentifier];
    if (!application) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorNotReachable
                                 message:@"Pages could not be reached."];
        }
        return nil;
    }
    // No launch flag is set to keep Pages from starting, because none exists: the guard is
    // the isPagesRunning check above. Launching an app on the owner's behalf is a side
    // effect they did not ask for.

    // `timeout` is in ticks (1/60 second), inherited from the classic Apple Event Manager.
    application.timeout = PagesEventTimeoutSeconds * 60;
    application.delegate = observer;
    return (SBApplication<PagesApplication> *)application;
}

/// A failed Apple event as this bridge reports it, with Pages' own error number and text.
+ (NSError *)eventFailure:(NSError *)failure {
    NSString *detail = failure.userInfo[@"ErrorString"] ?: failure.localizedDescription;
    return [self errorWithCode:PagesBridgeErrorEventFailed
                       message:[NSString stringWithFormat:@"Pages did not carry out an Apple "
                                                           "event (error %ld): %@",
                                                          (long)[PagesBridgeEventObserver
                                                                    codeOf:failure],
                                                          detail]];
}

/// YES, with `error` set, when an event of the call lost Pages. Asked before a call reports
/// that something was not found, since a lookup that failed finds nothing too.
+ (BOOL)lostPages:(PagesBridgeEventObserver *)observer error:(NSError **)error {
    if (!observer.lostError) return NO;
    if (error) *error = [self eventFailure:observer.lostError];
    return YES;
}

/// Returns `result`, or nil with `error` set when an event of the call lost Pages.
+ (nullable id)result:(id)result observedBy:(PagesBridgeEventObserver *)observer
                error:(NSError **)error {
    return [self lostPages:observer error:error] ? nil : result;
}

/// YES when the events sent since `observer.lastError` was cleared all succeeded; NO with
/// `error` set to the failure, prefixed with what was being done.
+ (BOOL)succeeded:(PagesBridgeEventObserver *)observer
            doing:(NSString *)action
            error:(NSError **)error {
    if (!observer.lastError) return YES;
    if (error) {
        NSError *failure = [self eventFailure:observer.lastError];
        *error = [self errorWithCode:PagesBridgeErrorEventFailed
                             message:[NSString stringWithFormat:@"%@: %@", action,
                                                                failure.localizedDescription]];
    }
    return NO;
}

/// The coercion AppleScript's `as text` performs, sent explicitly. See the file comment for
/// why `bodyText` cannot simply be declared `NSString *` instead. nil, with `error` set,
/// when Pages does not hand back text: an empty string would read as an empty body, and an
/// append built on it would erase the document.
+ (nullable NSString *)plainText:(id)richTextObject
                       observedBy:(PagesBridgeEventObserver *)observer
                            error:(NSError **)error {
    observer.lastError = nil;
    id coerced = nil;
    if ([richTextObject respondsToSelector:@selector(sendEvent:id:parameters:)]) {
        coerced = [richTextObject sendEvent:kAECoreSuite
                                         id:kAEGetData
                                 parameters:keyAERequestedType, @(typeUnicodeText), 0];
    }
    if (![coerced isKindOfClass:[NSString class]]) {
        if (error) {
            NSString *cause = observer.lastError
                                  ? [self eventFailure:observer.lastError].localizedDescription
                                  : @"it answered with something other than text.";
            *error = [self errorWithCode:PagesBridgeErrorTextUnreadable
                                 message:[@"Pages did not hand back the document's text: "
                                             stringByAppendingString:cause]];
        }
        return nil;
    }
    return coerced;
}

#pragma mark - Reads

+ (nullable id<PagesDocument>)documentWithIdentifier:(NSString *)identifier
                                        ofApplication:(SBApplication<PagesApplication> *)application {
    NSArray<id<PagesDocument>> *matching = [application.documents
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"id == %@", identifier]];
    SBObject<PagesDocument> *match = (SBObject<PagesDocument> *)matching.firstObject;
    if (!match) return nil;
    // `filteredArrayUsingPredicate:` returns a lazy "whose" specifier — its own
    // description prints `whose 'cmpd'{...}`, not a resolved element reference. Reading
    // *any* property directly off that, starting with `-id`, crashed inside `objc_retain`
    // with `EXC_BAD_ACCESS` — reproduced with a standalone, single-threaded repro with no
    // Swift and no concurrency involved, so it is a Scripting Bridge behaviour, not a
    // threading bug. `SBObject.get` — "forces the current object reference... to be
    // evaluated" — resolves it to a concrete element first, after which every property
    // access here is reliable.
    return (id<PagesDocument>)[match get];
}

/// The document, or nil with `error` set: to Pages being lost when an event of the call
/// lost it, otherwise to `PagesBridgeErrorDocumentNotFound`.
+ (nullable id<PagesDocument>)documentWithIdentifier:(NSString *)identifier
                                       ofApplication:(SBApplication<PagesApplication> *)application
                                          observedBy:(PagesBridgeEventObserver *)observer
                                               error:(NSError **)error {
    id<PagesDocument> document = [self documentWithIdentifier:identifier ofApplication:application];
    if (document && [document id].length > 0) return document;
    if ([self lostPages:observer error:error]) return nil;
    if (error) {
        *error = [self errorWithCode:PagesBridgeErrorDocumentNotFound
                             message:@"No open document in Pages has that identifier any more."];
    }
    return nil;
}

/// One row of the open-documents list: only what the listing shows.
+ (NSDictionary<NSString *, id> *)listingOfDocument:(id<PagesDocument>)document {
    NSURL *file = document.file;
    NSMutableDictionary<NSString *, id> *row = [@{
        @"id": [document id] ?: @"",
        @"name": document.name ?: @"",
        @"pageCount": @(document.pages.count),
        @"passwordProtected": @(document.passwordProtected),
        @"modified": @(document.modified),
    } mutableCopy];
    if (file) row[@"path"] = file.path ?: @"";
    return row;
}

/// One document as a dictionary, without its text: what `pages_get_document` and the
/// receipts show.
+ (NSDictionary<NSString *, id> *)summaryOfDocument:(id<PagesDocument>)document {
    NSMutableDictionary<NSString *, id> *summary = [[self listingOfDocument:document] mutableCopy];
    [summary addEntriesFromDictionary:@{
        @"sectionCount": @(document.sections.count),
        @"tableCount": @(document.tables.count),
        @"imageCount": @(document.images.count),
        @"chartCount": @(document.charts.count),
        @"facingPages": @(document.facingPages),
    }];
    id<PagesTemplate> template = document.documentTemplate;
    if (template) summary[@"templateName"] = template.name ?: @"";
    return summary;
}

+ (nullable NSArray<NSDictionary<NSString *, id> *> *)openDocumentsWithError:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;

    NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
    for (id<PagesDocument> document in application.documents) {
        [results addObject:[self listingOfDocument:document]];
    }
    return [self result:results observedBy:observer error:error];
}

/// How many characters `text` holds as Swift counts them: composed character sequences.
+ (NSInteger)characterCountOf:(NSString *)text {
    __block NSInteger count = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                                     | NSStringEnumerationSubstringNotRequired
                          usingBlock:^(NSString *substring, NSRange range, NSRange enclosing,
                                       BOOL *stop) {
                              count += 1;
                          }];
    return count;
}

+ (nullable NSDictionary<NSString *, id> *)
    documentWithIdentifier:(NSString *)identifier
             includingBody:(BOOL)includingBody
                  firstPage:(NSInteger)firstPage
                   lastPage:(NSInteger)lastPage
            characterBudget:(NSInteger)characterBudget
                       error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return nil;

    NSMutableDictionary<NSString *, id> *detail = [[self summaryOfDocument:document] mutableCopy];
    if (includingBody) {
        // A document with no body text (page layout) has nothing to coerce: its body is
        // empty, not unreadable.
        if (!document.documentBody) {
            detail[@"bodyText"] = @"";
        } else {
            NSString *body = [self plainText:document.bodyText observedBy:observer error:error];
            if (!body) return nil;
            detail[@"bodyText"] = body;
        }
    }
    if (firstPage >= 1 && lastPage >= firstPage) {
        NSInteger pageCount = [detail[@"pageCount"] integerValue];
        NSMutableArray<NSString *> *pageTexts = [NSMutableArray array];
        BOOL complete = YES;
        NSInteger read = 0;
        // The pages are walked by fast enumeration, which is the access verified against
        // the running app. A page outside the range is only skipped, so it costs no Apple
        // event of its own: the event is the text coercion.
        NSInteger number = 0;
        for (id<PagesPage> page in document.pages) {
            number += 1;
            if (number < firstPage) continue;
            if (number > lastPage) break;
            NSString *text = [self plainText:page.bodyText observedBy:observer error:error];
            if (!text) return nil;
            [pageTexts addObject:text];
            read += [self characterCountOf:text];
            if (characterBudget > 0 && read >= characterBudget && number < lastPage
                && number < pageCount) {
                complete = NO;
                break;
            }
        }
        detail[@"pageTexts"] = pageTexts;
        detail[@"pagesComplete"] = @(complete);
    }
    return [self result:detail observedBy:observer error:error];
}

#pragma mark - Writes

/// The half of document creation shared by the plain-body and styled-paragraph forms:
/// resolve the template if one was named, ask for the document class, create it, and insert
/// it into `application.documents`. Returns the still-untitled document with an empty body;
/// the caller sets `bodyText` afterwards, once, in whichever shape it needs.
+ (nullable id<PagesDocument>)insertedDocumentWithTemplateName:(nullable NSString *)templateName
                                                 ofApplication:(SBApplication<PagesApplication> *)application
                                                    observedBy:(PagesBridgeEventObserver *)observer
                                                         error:(NSError **)error {
    NSDictionary *properties = @{};
    if (templateName.length > 0) {
        // One walk both finds the template and gathers every name, so a name Pages does not
        // have is answered with the ones it does without walking the templates again.
        id<PagesTemplate> match;
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (id<PagesTemplate> candidate in application.templates) {
            NSString *name = candidate.name;
            if (name.length == 0) continue;
            [names addObject:name];
            if (!match && [name caseInsensitiveCompare:templateName] == NSOrderedSame) {
                match = candidate;
            }
        }
        if ([self lostPages:observer error:error]) return nil;
        if (!match) {
            if (error) {
                *error = [NSError errorWithDomain:PagesBridgeErrorDomain
                                             code:PagesBridgeErrorTemplateNotFound
                                         userInfo:@{
                                             NSLocalizedDescriptionKey:
                                                 @"No installed template has that name.",
                                             PagesBridgeInstalledTemplatesKey: names,
                                         }];
            }
            return nil;
        }
        properties = @{@"documentTemplate": match};
    }

    Class documentClass = [application classForScriptingClass:@"document"];
    if (!documentClass) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorCreateRefused
                                 message:@"Pages did not offer its document class."];
        }
        return nil;
    }

    // Properties are a dictionary of typed values, never text spliced into a script.
    id<PagesDocument> document = [[documentClass alloc] initWithProperties:properties];
    if (!document) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorCreateRefused
                                 message:@"Pages would not create the document."];
        }
        return nil;
    }

    // Insert before touching anything else. Scripting Bridge: an object "is not viable in
    // the application until it has been added to its container. Consequently, you cannot
    // set or access its properties until it's been added."
    observer.lastError = nil;
    [application.documents addObject:document];
    if (![self succeeded:observer doing:@"Pages did not create the document" error:error]) {
        return nil;
    }

    if ([document id].length == 0) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorCreateRefused
                                 message:@"Pages created the document but did not return an "
                                          "identifier for it. Check pages_list_documents before "
                                          "trying again, so a second copy is not made."];
        }
        return nil;
    }
    return document;
}

/// Splits the paragraphs' text on `\n` into Pages paragraphs and applies `font`/`size` and,
/// when all three color keys are present, `color` to each, by index — the entire scriptable
/// surface of a rich-text paragraph, confirmed against the running app. `paragraphs` carries
/// one dictionary per paragraph, in order: `{"text", "font", "size", "colorRed",
/// "colorGreen", "colorBlue"}` (the color keys are all-or-nothing per paragraph — absent
/// means leave Pages' own default color alone). The count of paragraphs actually present
/// afterward is trusted over `paragraphs.count`, so a mismatch never walks off the end of
/// what Pages made. NO, with `error` set, when Pages refused an event.
+ (BOOL)applyStyledParagraphs:(NSArray<NSDictionary<NSString *, id> *> *)paragraphs
                   toDocument:(id<PagesDocument>)document
                   observedBy:(PagesBridgeEventObserver *)observer
                        error:(NSError **)error {
    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:paragraphs.count];
    for (NSDictionary<NSString *, id> *spec in paragraphs) {
        [texts addObject:spec[@"text"] ?: @""];
    }
    observer.lastError = nil;
    document.bodyText = [texts componentsJoinedByString:@"\n"];
    if (![self succeeded:observer doing:@"Pages did not take the new body" error:error]) {
        return NO;
    }

    id<PagesRichText> richText = (id<PagesRichText>)document.bodyText;
    SBElementArray<id<PagesRichTextParagraph>> *richParagraphs = richText.paragraphs;
    NSUInteger count = MIN(paragraphs.count, richParagraphs.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSDictionary<NSString *, id> *spec = paragraphs[i];
        // Never resolved with `.get` — see the note on `PagesRichTextParagraph` above.
        id<PagesRichTextParagraph> paragraph = [richParagraphs objectAtIndex:i];
        NSString *font = spec[@"font"];
        NSNumber *size = spec[@"size"];
        if (font.length > 0) paragraph.font = font;
        if (size) paragraph.size = size.doubleValue;
        NSNumber *red = spec[@"colorRed"], *green = spec[@"colorGreen"], *blue = spec[@"colorBlue"];
        if (red && green && blue) {
            paragraph.color = [NSColor colorWithCalibratedRed:red.doubleValue
                                                          green:green.doubleValue
                                                           blue:blue.doubleValue
                                                          alpha:1.0];
        }
    }
    return [self succeeded:observer
                     doing:@"Pages took the text but did not style every paragraph"
                     error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    createDocumentWithTemplateName:(nullable NSString *)templateName
                    initialBodyText:(nullable NSString *)bodyText
                              error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;

    id<PagesDocument> document = [self insertedDocumentWithTemplateName:templateName
                                                          ofApplication:application
                                                             observedBy:observer
                                                                  error:error];
    if (!document) return nil;

    if (bodyText.length > 0) {
        observer.lastError = nil;
        document.bodyText = bodyText;
        if (![self succeeded:observer
                       doing:@"Pages created the document but did not take its body"
                       error:error]) {
            return nil;
        }
    }
    return [self result:[self summaryOfDocument:document] observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    createDocumentWithTemplateName:(nullable NSString *)templateName
                   styledParagraphs:(NSArray<NSDictionary<NSString *, id> *> *)paragraphs
                              error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;

    id<PagesDocument> document = [self insertedDocumentWithTemplateName:templateName
                                                          ofApplication:application
                                                             observedBy:observer
                                                                  error:error];
    if (!document) return nil;
    if (![self applyStyledParagraphs:paragraphs
                          toDocument:document
                          observedBy:observer
                               error:error]) {
        return nil;
    }
    return [self result:[self summaryOfDocument:document] observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)openDocumentAtPath:(NSString *)path
                                                  waitingUpTo:(NSInteger)seconds
                                                        error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;

    NSURL *url = [NSURL fileURLWithPath:path];
    // Pages shows its own password prompt here when the file is protected, and answers the
    // event only once someone answers the prompt — there is no way to see that coming from
    // the dictionary, and no parameter on `open` to supply a password. The event is given
    // the whole wait the caller allows instead of the usual event timeout.
    application.timeout = seconds * 60;
    observer.lastError = nil;
    id<PagesDocument> opened = (id<PagesDocument>)[application open:url];
    application.timeout = PagesEventTimeoutSeconds * 60;
    if (observer.lastError
        && [PagesBridgeEventObserver codeOf:observer.lastError] == errAETimeout) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorNoAnswer
                                 message:@"Pages did not answer the open command in time."];
        }
        return nil;
    }
    if (![self succeeded:observer doing:@"Pages did not open the file" error:error]) return nil;
    if (!opened) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorOpenRefused
                                 message:@"Pages did not open the file at that path. Check "
                                          "the path exists and is a Pages document."];
        }
        return nil;
    }

    id<PagesDocument> document = [self documentWithIdentifier:[opened id] ?: @""
                                                ofApplication:application];
    if (!document) document = opened;
    return [self result:[self summaryOfDocument:document] observedBy:observer error:error];
}

/// The document and the body Pages holds after a write, as `setBodyText:` returns them.
/// The body is left out when Pages does not hand it back: the write has already happened.
+ (nullable NSDictionary<NSString *, id> *)writtenDocument:(id<PagesDocument>)document
                                                observedBy:(PagesBridgeEventObserver *)observer
                                                     error:(NSError **)error {
    NSMutableDictionary<NSString *, id> *detail = [[self summaryOfDocument:document] mutableCopy];
    NSString *body = [self plainText:document.bodyText observedBy:observer error:nil];
    if (body) detail[@"bodyText"] = body;
    return [self result:detail observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    setBodyText:(NSString *)text
    ofDocumentWithIdentifier:(NSString *)identifier
                        error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return nil;

    observer.lastError = nil;
    document.bodyText = text;
    if (![self succeeded:observer doing:@"Pages did not take the new body" error:error]) {
        return nil;
    }
    return [self writtenDocument:document observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    setStyledParagraphs:(NSArray<NSDictionary<NSString *, id> *> *)paragraphs
    ofDocumentWithIdentifier:(NSString *)identifier
                        error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return nil;
    if (![self applyStyledParagraphs:paragraphs
                          toDocument:document
                          observedBy:observer
                               error:error]) {
        return nil;
    }
    return [self writtenDocument:document observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    saveDocumentWithIdentifier:(NSString *)identifier
                            toPath:(nullable NSString *)path
                             error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return nil;

    NSURL *destination = path.length > 0 ? [NSURL fileURLWithPath:path] : document.file;
    if (!destination) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorNeverSaved
                                 message:@"This document has never been saved and no path "
                                          "was given, so there is nowhere to save it to."];
        }
        return nil;
    }
    observer.lastError = nil;
    [document saveIn:destination as:PagesSaveableFormatPages];
    if (![self succeeded:observer doing:@"Pages did not save the document" error:error]) {
        return nil;
    }
    // Read again: `file` is where Pages holds the document now, which the caller compares
    // with the destination, since `saveIn:as:` can leave it where it was without an error.
    return [self result:[self summaryOfDocument:document] observedBy:observer error:error];
}

+ (nullable NSDictionary<NSString *, id> *)
    closeDocumentWithIdentifier:(NSString *)identifier
                          saving:(BOOL)saving
                           error:(NSError **)error {
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return nil;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return nil;

    if (saving && !document.file) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorNeverSaved
                                 message:@"This document has never been saved. Closing with "
                                          "saving:true would make Pages show its own save "
                                          "panel and block waiting for it. Call "
                                          "pages_save_document with a path first, then close."];
        }
        return nil;
    }

    // Read the record before it disappears: once the document is closed there is nothing
    // left to describe, and the receipt for something that cannot be undone from here is
    // the only record the caller gets.
    NSDictionary<NSString *, id> *record = [self summaryOfDocument:document];
    if ([self lostPages:observer error:error]) return nil;
    observer.lastError = nil;
    [document closeSaving:(saving ? 'yes ' : PagesSaveOptionsNo) savingIn:nil];
    if (![self succeeded:observer doing:@"Pages did not close the document" error:error]) {
        return nil;
    }
    return record;
}

/// The four-character code of each export format this server names.
+ (BOOL)exportFormatCode:(NSString *)format into:(OSType *)outCode {
    NSDictionary<NSString *, NSNumber *> *codes = @{
        @"pdf": @(PagesExportFormatPDF),
        @"word": @(PagesExportFormatWord),
        @"epub": @(PagesExportFormatEPUB),
        @"rtf": @(PagesExportFormatRTF),
        @"plain_text": @(PagesExportFormatPlainText),
        @"pages09": @(PagesExportFormatPages09),
    };
    NSNumber *code = codes[format];
    if (!code) return NO;
    *outCode = (OSType)code.unsignedIntValue;
    return YES;
}

+ (BOOL)exportDocumentWithIdentifier:(NSString *)identifier
                              toPath:(NSString *)path
                              format:(NSString *)format
                               error:(NSError **)error {
    OSType formatCode;
    if (![self exportFormatCode:format into:&formatCode]) {
        if (error) {
            *error = [self errorWithCode:PagesBridgeErrorWriteRefused
                                 message:@"Pages has no export format by that name."];
        }
        return NO;
    }
    PagesBridgeEventObserver *observer = [PagesBridgeEventObserver new];
    SBApplication<PagesApplication> *application = [self applicationObservedBy:observer
                                                                         error:error];
    if (!application) return NO;
    id<PagesDocument> document = [self documentWithIdentifier:identifier
                                                ofApplication:application
                                                   observedBy:observer
                                                        error:error];
    if (!document) return NO;

    // Reaches ordinary locations well beyond Desktop/Documents/Downloads — a plain /tmp path
    // and a brand-new folder under the home directory both work. Whatever narrower boundary
    // Pages' own sandbox draws, a refusal is surfaced through `error` rather than routed
    // around.
    observer.lastError = nil;
    [document exportTo:[NSURL fileURLWithPath:path] as:formatCode withProperties:nil];
    return [self succeeded:observer doing:@"Pages did not export the document" error:error];
}

@end
