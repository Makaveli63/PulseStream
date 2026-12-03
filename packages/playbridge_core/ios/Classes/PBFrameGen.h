// SPDX-License-Identifier: AGPL-3.0-only
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Frame generation (optical flow, like Asobi): the frame halfway between two
/// decoded BGRA frames, drawn on the GPU with Metal.
@interface PBFrameGen : NSObject
- (nullable instancetype)init;
/// A new +1 retained BGRA pixel buffer, or NULL.
- (nullable CVPixelBufferRef)newMidFrom:(CVPixelBufferRef)prev to:(CVPixelBufferRef)cur CF_RETURNS_RETAINED;
@end

NS_ASSUME_NONNULL_END
