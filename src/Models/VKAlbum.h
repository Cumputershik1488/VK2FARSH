//
//  VKAlbum.h
//  VK2U — альбом фотографий или видеозаписей.
//

#import <Foundation/Foundation.h>

@interface VKAlbum : NSObject

@property (nonatomic, assign) long long albumId;
@property (nonatomic, assign) long long ownerId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSInteger size;
@property (nonatomic, copy) NSString *thumb;

+ (VKAlbum *)albumFromJson:(NSDictionary *)json;

/// «33 фотографии» — с правильным окончанием.
- (NSString *)sizeText;

@end
