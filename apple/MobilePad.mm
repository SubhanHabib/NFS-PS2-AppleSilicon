// Embed the same UIKit pad that NFS PS3 Recomps places over its Metal view.
#import "touch_pad.mm"
#include "../retail/Bridge.h"

extern "C" void cellPad_set_touch_state(int on,unsigned buttons,unsigned lx,unsigned ly,unsigned rx,unsigned ry) {
    hp2_touch_input(on ? buttons : 0,lx,ly,rx,ry);
}

@interface PS2PadElement : UIAccessibilityElement
@property(nonatomic,copy) void (^activate)(void);
@end
@implementation PS2PadElement
- (BOOL)accessibilityActivate { self.activate(); return YES; }
@end

// Use the shared renderer's actual hit rectangles for accessibility and UI tests.
@interface PortTouchPad (GameControls)
- (CGRect)controlRect:(int)index;
@end
@implementation PortTouchPad (GameControls)
- (CGRect)controlRect:(int)index { return index==NBUTTONS ? _menuRect : _rect[index]; }
@end

@interface PS2TouchPad : PortTouchPad
@property(nonatomic,copy) void (^openMenu)(void);
@end
static __weak PS2TouchPad *activePad;

extern "C" void port_game_menu_show(void) { PS2TouchPad *pad=activePad; if (pad) pad.openMenu(); }

@implementation PS2TouchPad
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.accessibilityElements) {
        NSArray *labels=@[@"Back △",@"Help ○",@"Gas ×",@"Brake □",@"Up",@"Right",@"Down",@"Left",
                          @"L1",@"L2",@"R1",@"R2",@"Select",@"Start",@"L3",@"R3",@"Menu"];
        NSMutableArray *elements=[NSMutableArray array];
        for (int i=0;i<=NBUTTONS;i++) {
            PS2PadElement *item=[[PS2PadElement alloc] initWithAccessibilityContainer:self];
            item.accessibilityLabel=labels[i];
            item.accessibilityTraits=UIAccessibilityTraitButton;
            __weak PS2TouchPad *pad=self;
            item.activate=^{
                if (i==NBUTTONS) { if (pad) pad.openMenu(); return; }
                hp2_touch_input(kButtons[i].mask,128,128,128,128);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,150*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
                    [pad publish];
                });
            };
            [elements addObject:item];
        }
        self.accessibilityElements=elements;
    }
    for (int i=0;i<=NBUTTONS;i++) {
        UIAccessibilityElement *element=self.accessibilityElements[i];
        element.accessibilityFrameInContainerSpace=[self controlRect:i];
    }
}
@end

extern "C" UIView *nfs_make_touch_pad(void (^menu)(void)) {
    PS2TouchPad *pad=[[PS2TouchPad alloc] initWithFrame:CGRectZero];
    pad.openMenu=menu;
    activePad=pad;
    return pad;
}
