/* draw.h for the Sonata: HelloGLKit/draw.h's declarations, without CoreGraphics and the Metal bridge */
#ifndef SONATA_DRAW_H
#define SONATA_DRAW_H
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#include <stdbool.h>
typedef unsigned char Boolean;     /* MacTypes.h, which missing.h had through CoreGraphics on iOS */
typedef struct { double x, y; } CGPoint;
typedef struct { double width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
extern float _rotation;
extern int exited, intro;
extern char *TANKDIR;
typedef enum { senemy_seen, sfire, sgame_begin, sgame_end, skill, smove, smove_blocked, sobject_explodes,
               ssalvo_fired, suser_died, suser_shoots, slast_sound } sound_t;
void resetdraw(void);
void drawLineRel(float x1, float y1, float x2, float y2, unsigned long drawforeground);
void cbzone_main(int argc, const char* const argv[]);
void cbzone_while(void);
void staticscreen(void);
void introscreen(void);
void mytouch(void);
void myaccel(float acceleration_x, float acceleration_y);
void init_event(void);
void staticscore();
void msgrefresh(void);
void sound(char *soundName, int soundid);
void playsound(sound_t);
void myexit(int);
void rot(float,float,float,float,float,float);
void char_tab(int);
void fcoord(float x0, float y0, float x1, float y1);
void fline(float x0, float y0, float x1, float y1);
void drawintro(void);
void loadDefaults(void);
#endif
