#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@interface GPArchive : NSObject
+ (nullable NSArray<NSData *> *)candidateKeys:(NSString *)path error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(candidateKeys(_:));
+ (nullable NSData *)decryptScript:(NSData *)bytes key:(NSData *)key error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(decryptScript(_:key:));
+ (nullable NSData *)decryptGodot4:(NSData *)bytes key:(NSData *)key magic:(BOOL)magic error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(decryptGodot4(_:key:magic:));
+ (nullable NSArray<NSDictionary *> *)entriesAtPath:(NSString *)path error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(entries(at:));
+ (BOOL)extractPath:(NSString *)path entry:(NSString *)entry destination:(NSString *)destination limit:(uint64_t)limit position:(uint64_t)position index:(uint64_t)index error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(extract(_:entry:destination:limit:position:index:));
+ (BOOL)extractPath:(NSString *)path entry:(NSString *)entry destination:(NSString *)destination limit:(uint64_t)limit position:(uint64_t)position index:(uint64_t)index progress:(BOOL (^)(uint64_t completed, uint64_t total))progress error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(extract(_:entry:destination:limit:position:index:progress:));
+ (BOOL)extractPath:(NSString *)path entry:(NSString *)entry destination:(NSString *)destination limit:(uint64_t)limit position:(uint64_t)position index:(uint64_t)index begin:(uint64_t)begin end:(uint64_t)end progress:(BOOL (^)(uint64_t completed, uint64_t total))progress error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(extractRange(_:entry:destination:limit:position:index:begin:end:progress:));
+ (BOOL)createPath:(NSString *)path files:(NSArray<NSString *> *)files names:(NSArray<NSString *> *)names error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(create(_:files:names:));
@end

@interface GPRar : NSObject
+ (nullable NSArray<NSDictionary *> *)entriesAtPath:(NSString *)path progress:(BOOL (^)(uint64_t, uint64_t))progress error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(entries(at:progress:));
+ (BOOL)extractPath:(NSString *)path names:(NSArray<NSString *> *)names destinations:(NSArray<NSString *> *)destinations sizes:(NSArray<NSNumber *> *)sizes progress:(BOOL (^)(uint64_t, uint64_t))progress error:(NSError * _Nullable * _Nullable)error NS_SWIFT_NAME(extract(_:names:destinations:sizes:progress:));
@end
NS_ASSUME_NONNULL_END
