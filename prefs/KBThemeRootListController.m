#import "KBThemeRootListController.h"
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import <spawn.h>
#import <notify.h>

#define KB_DOMAIN @"com.ganbi.kbtheme"
#define KB_NOTIFY "com.ganbi.kbtheme/prefschanged"

@interface KBThemeRootListController () <PHPickerViewControllerDelegate>
@end

static UIImage *KBScaled(UIImage *img, CGFloat maxEdge) {
    CGSize s = img.size;
    CGFloat m = MAX(s.width, s.height);
    if (m <= maxEdge) return img;
    CGFloat k = maxEdge / m;
    CGSize ns = CGSizeMake(floor(s.width * k), floor(s.height * k));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:ns format:fmt];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [img drawInRect:CGRectMake(0, 0, ns.width, ns.height)];
    }];
}

@implementation KBThemeRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

#pragma mark - Background image

- (void)chooseImage {
    PHPickerConfiguration *cfg = [[PHPickerConfiguration alloc] init];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 1;
    PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    PHPickerResult *result = results.firstObject;
    if (!result || ![result.itemProvider canLoadObjectOfClass:[UIImage class]]) return;

    __weak typeof(self) weakSelf = self;
    [result.itemProvider loadObjectOfClass:[UIImage class] completionHandler:^(id obj, NSError *error) {
        if (![obj isKindOfClass:[UIImage class]]) return;
        UIImage *small = KBScaled((UIImage *)obj, 1200);
        NSData *jpg = UIImageJPEGRepresentation(small, 0.7);
        if (!jpg) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:KB_DOMAIN];
            [ud setObject:jpg forKey:@"bgImageData"];
            [ud setBool:YES forKey:@"bgImageEnabled"];
            [ud synchronize];
            notify_post(KB_NOTIFY);
            [weakSelf reloadSpecifiers];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf showMessage:@"Background image saved."];
            });
        });
    }];
}

- (void)removeImage {
    NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:KB_DOMAIN];
    [ud removeObjectForKey:@"bgImageData"];
    [ud setBool:NO forKey:@"bgImageEnabled"];
    [ud synchronize];
    notify_post(KB_NOTIFY);
    [self reloadSpecifiers];
    [self showMessage:@"Background image removed."];
}

- (void)showMessage:(NSString *)text {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:text
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Respring

- (void)respring {
    pid_t pid;
    const char *a1[] = {"sbreload", NULL};
    if (posix_spawn(&pid, "/usr/bin/sbreload", NULL, NULL, (char *const *)a1, NULL) != 0) {
        const char *a2[] = {"killall", "-9", "SpringBoard", NULL};
        posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)a2, NULL);
    }
}

@end
