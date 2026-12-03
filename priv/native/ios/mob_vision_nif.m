/* mob_vision_nif — iOS on-device OCR tier-1 plugin NIF (Objective-C).
 *
 * Runs the Vision framework (VNRecognizeTextRequest) on a CGImage loaded from
 * an image FILE path — no camera, no photo-library access, no permission.
 * Compiled as ObjC (-fobjc-arc) via the plugin objc-NIF path (manifest
 * lang: :objc).
 *
 * Delivered message shapes:
 *   text  -> {vision, text,  <<utf8>>}   (full recognized text; "" if none)
 *   words -> {vision, words, [#{text, box => #{x,y,w,h}, confidence}]}  (opt-in)
 *   lines -> {vision, lines, [#{text, box => #{x,y,w,h}, confidence}]}  (opt-in)
 *   error -> {vision, error, <<reason>>} (e.g. "no_image")
 *
 * Boxes are normalized to the image as displayed (the file's EXIF orientation
 * is handed to Vision), origin top-left; Vision's own origin is bottom-left.
 *
 * The request arg is JSON {"path", "languages", "words", "lines"}; parsed with
 * NSJSONSerialization. Recognition runs on a background queue (Vision is
 * synchronous and can be slow), delivering asynchronously to the caller pid.
 */
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#include <erl_nif.h>

static ERL_NIF_TERM vision_utf8(ErlNifEnv *e, NSString *s) {
    const char *utf8 = s ? [s UTF8String] : "";
    if (!utf8)
        utf8 = "";
    size_t len = strlen(utf8);
    ErlNifBinary bin;
    enif_alloc_binary(len, &bin);
    memcpy(bin.data, utf8, len);
    return enif_make_binary(e, &bin);
}

// Deliver {vision, <tag>, <utf8 binary>} to `pid`.
static void vision_send(ErlNifPid pid, const char *tag, NSString *s) {
    ErlNifEnv *e = enif_alloc_env();
    ERL_NIF_TERM msg = enif_make_tuple3(e, enif_make_atom(e, "vision"), enif_make_atom(e, tag),
                                        vision_utf8(e, s));
    enif_send(NULL, &pid, e, msg);
    enif_free_env(e);
}

// One recognized word or line: its text, Vision box (normalized, bottom-left
// origin) and confidence.
@interface MobVisionBox : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic) CGRect box;
@property(nonatomic) float confidence;
@end
@implementation MobVisionBox
@end

static double vision_clamp01(double v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }

// Deliver {vision, <tag>, [#{text, box => #{x, y, w, h}, confidence}]} with
// each box flipped to a top-left origin.
static void vision_send_boxes(ErlNifPid pid, const char *tag, NSArray<MobVisionBox *> *items) {
    ErlNifEnv *e = enif_alloc_env();
    ERL_NIF_TERM box_keys[4] = {enif_make_atom(e, "x"), enif_make_atom(e, "y"),
                                enif_make_atom(e, "w"), enif_make_atom(e, "h")};
    ERL_NIF_TERM item_keys[3] = {enif_make_atom(e, "text"), enif_make_atom(e, "box"),
                                 enif_make_atom(e, "confidence")};
    ERL_NIF_TERM list = enif_make_list(e, 0);
    for (NSInteger i = (NSInteger)items.count - 1; i >= 0; i--) {
        MobVisionBox *it = items[(NSUInteger)i];
        CGRect r = it.box;
        double x = vision_clamp01(r.origin.x);
        double y = vision_clamp01(1.0 - r.origin.y - r.size.height);
        double w = vision_clamp01(r.origin.x + r.size.width) - x;
        double h = vision_clamp01(1.0 - r.origin.y) - y;
        ERL_NIF_TERM box_vals[4] = {enif_make_double(e, x), enif_make_double(e, y),
                                    enif_make_double(e, w < 0 ? 0 : w),
                                    enif_make_double(e, h < 0 ? 0 : h)};
        ERL_NIF_TERM box;
        enif_make_map_from_arrays(e, box_keys, box_vals, 4, &box);
        ERL_NIF_TERM item_vals[3] = {vision_utf8(e, it.text), box,
                                     enif_make_double(e, vision_clamp01(it.confidence))};
        ERL_NIF_TERM item;
        enif_make_map_from_arrays(e, item_keys, item_vals, 3, &item);
        list = enif_make_list_cell(e, item, list);
    }
    ERL_NIF_TERM msg =
        enif_make_tuple3(e, enif_make_atom(e, "vision"), enif_make_atom(e, tag), list);
    enif_send(NULL, &pid, e, msg);
    enif_free_env(e);
}

static CGImagePropertyOrientation vision_orientation(UIImageOrientation o) {
    switch (o) {
    case UIImageOrientationUp:
        return kCGImagePropertyOrientationUp;
    case UIImageOrientationDown:
        return kCGImagePropertyOrientationDown;
    case UIImageOrientationLeft:
        return kCGImagePropertyOrientationLeft;
    case UIImageOrientationRight:
        return kCGImagePropertyOrientationRight;
    case UIImageOrientationUpMirrored:
        return kCGImagePropertyOrientationUpMirrored;
    case UIImageOrientationDownMirrored:
        return kCGImagePropertyOrientationDownMirrored;
    case UIImageOrientationLeftMirrored:
        return kCGImagePropertyOrientationLeftMirrored;
    case UIImageOrientationRightMirrored:
        return kCGImagePropertyOrientationRightMirrored;
    }
    return kCGImagePropertyOrientationUp;
}

// Requested codes → codes Vision supports, in order: an exact match wins
// ("fr-FR"), else the language itself or its first supported regional
// variant ("fr" → "fr-FR"; "fr-CA" → "fr-FR" when Vision has no fr-CA);
// Chinese by script ("zh-TW" → "zh-Hant", "zh-CN" → "zh-Hans").
// Unsupported codes are dropped (Vision fails the whole
// request on one it does not know).
// Vision names Chinese by script (zh-Hans, zh-Hant), apps often by region:
// Taiwan, Hong Kong and Macau write Traditional, mainland China and Singapore
// Simplified. nil when `code` isn't Chinese or names neither.
static NSString *vision_chinese_script(NSString *code) {
    NSArray<NSString *> *tags = [[code lowercaseString] componentsSeparatedByString:@"-"];
    if (tags.count < 2 || ![tags[0] isEqualToString:@"zh"])
        return nil;
    for (NSString *t in tags) {
        if ([@[ @"hant", @"tw", @"hk", @"mo" ] containsObject:t])
            return @"zh-Hant";
        if ([@[ @"hans", @"cn", @"sg" ] containsObject:t])
            return @"zh-Hans";
    }
    return nil;
}

static NSArray<NSString *> *vision_languages(VNRecognizeTextRequest *req,
                                             NSArray<NSString *> *requested) {
    NSArray<NSString *> *supported = [req supportedRecognitionLanguagesAndReturnError:nil] ?: @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id code in requested) {
        if (![code isKindOfClass:[NSString class]])
            continue;
        NSString *want = [(NSString *)code stringByReplacingOccurrencesOfString:@"_"
                                                                     withString:@"-"];
        NSString *hit = nil;
        for (NSString *s in supported)
            if ([s caseInsensitiveCompare:want] == NSOrderedSame) {
                hit = s;
                break;
            }
        if (!hit) {
            NSString *script = vision_chinese_script(want);
            if (script)
                for (NSString *s in supported)
                    if ([s caseInsensitiveCompare:script] == NSOrderedSame) {
                        hit = s;
                        break;
                    }
        }
        if (!hit) {
            NSString *base = [[want componentsSeparatedByString:@"-"].firstObject lowercaseString];
            NSString *prefix = [base stringByAppendingString:@"-"];
            for (NSString *s in supported)
                if ([[s lowercaseString] isEqualToString:base] ||
                    [[s lowercaseString] hasPrefix:prefix]) {
                    hit = s;
                    break;
                }
        }
        if (hit && ![out containsObject:hit])
            [out addObject:hit];
    }
    return out;
}

static void vision_recognize(ErlNifPid pid, NSString *path, NSArray<NSString *> *languages,
                             BOOL want_words, BOOL want_lines) {
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img || !img.CGImage) {
        vision_send(pid, "error", @"no_image");
        return;
    }

    VNImageRequestHandler *handler =
        [[VNImageRequestHandler alloc] initWithCGImage:img.CGImage
                                           orientation:vision_orientation(img.imageOrientation)
                                               options:@{}];

    VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc]
        initWithCompletionHandler:^(VNRequest *request, NSError *error) {
          if (error) {
              vision_send(pid, "error", error.localizedDescription ?: @"recognition_failed");
              return;
          }
          NSMutableArray<NSString *> *texts = [NSMutableArray array];
          NSMutableArray<MobVisionBox *> *words = [NSMutableArray array];
          NSMutableArray<MobVisionBox *> *lines = [NSMutableArray array];
          NSRegularExpression *token = [NSRegularExpression regularExpressionWithPattern:@"\\S+"
                                                                                 options:0
                                                                                   error:nil];
          for (VNRecognizedTextObservation *obs in request.results) {
              VNRecognizedText *top = [[obs topCandidates:1] firstObject];
              if (!top.string)
                  continue;
              [texts addObject:top.string];
              if (want_lines) {
                  MobVisionBox *line = [MobVisionBox new];
                  line.text = top.string;
                  line.box = obs.boundingBox;
                  line.confidence = top.confidence;
                  [lines addObject:line];
              }
              if (want_words) {
                  NSArray<NSTextCheckingResult *> *matches =
                      [token matchesInString:top.string
                                     options:0
                                       range:NSMakeRange(0, top.string.length)];
                  for (NSTextCheckingResult *m in matches) {
                      VNRectangleObservation *wb = [top boundingBoxForRange:m.range error:nil];
                      MobVisionBox *word = [MobVisionBox new];
                      word.text = [top.string substringWithRange:m.range];
                      word.box = wb ? wb.boundingBox : obs.boundingBox;
                      word.confidence = top.confidence;
                      [words addObject:word];
                  }
              }
          }
          vision_send(pid, "text", [texts componentsJoinedByString:@"\n"]);
          if (want_words)
              vision_send_boxes(pid, "words", words);
          if (want_lines)
              vision_send_boxes(pid, "lines", lines);
        }];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    req.usesLanguageCorrection = YES;
    if (languages.count > 0) {
        NSArray<NSString *> *langs = vision_languages(req, languages);
        if (langs.count > 0)
            req.recognitionLanguages = langs;
    }

    NSError *err = nil;
    [handler performRequests:@[ req ] error:&err];
    if (err)
        vision_send(pid, "error", err.localizedDescription ?: @"recognition_failed");
}

static ERL_NIF_TERM nif_recognize_text(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
    (void)argc;
    ErlNifPid pid;
    enif_self(env, &pid);

    ErlNifBinary req;
    if (!enif_inspect_binary(env, argv[0], &req) &&
        !enif_inspect_iolist_as_binary(env, argv[0], &req))
        return enif_make_badarg(env);

    NSData *data = [NSData dataWithBytes:req.data length:req.size];
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    BOOL is_dict = [json isKindOfClass:[NSDictionary class]];
    NSString *path = is_dict ? json[@"path"] : nil;
    NSArray *langs = is_dict ? json[@"languages"] : @[];
    BOOL words = is_dict && [json[@"words"] isKindOfClass:[NSNumber class]] && [json[@"words"] boolValue];
    BOOL lines = is_dict && [json[@"lines"] isKindOfClass:[NSNumber class]] && [json[@"lines"] boolValue];
    if (![path isKindOfClass:[NSString class]]) {
        vision_send(pid, "error", @"bad_request");
        return enif_make_atom(env, "ok");
    }
    if (![langs isKindOfClass:[NSArray class]])
        langs = @[];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
      vision_recognize(pid, path, langs, words, lines);
    });
    return enif_make_atom(env, "ok");
}

static ErlNifFunc nif_funcs[] = {
    {"recognize_text", 1, nif_recognize_text, 0},
};

ERL_NIF_INIT(mob_vision_nif, nif_funcs, NULL, NULL, NULL, NULL)
