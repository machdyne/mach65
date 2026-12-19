/*
 * mach65 -- the firmware's USB side where the gateware has no USB host
 * controller for the I/O processor (the SNES: its pads are read by
 * usb_hid_host in the gateware, and come in on the pad inputs). Every
 * call says there is nothing there.
 * Sources: none but our own code.
 */
#include "usb.h"

int usb_init(void) { return 0; }
void usb_step(void) { }
int usb_dev_info(int n, usb_dev_info_t *di) { (void)n; (void)di; return 0; }
int usb_keyboard_block(int blk) { (void)blk; return -1; }
int usb_pad_inputs(int n, uint32_t *in) { (void)n; (void)in; return 0; }
int usb_pad_info(int n, uint16_t *vid, uint16_t *pid, const hidpad_t **lay) { (void)n; (void)vid; (void)pid; (void)lay; return 0; }
int usb_drive_ready(void) { return 0; }
int usb_drive_changed(void) { return 0; }
uint32_t usb_drive_sectors(void) { return 0; }
int usb_drive_read(uint32_t lba, uint8_t *buf) { (void)lba; (void)buf; return 1; }
