#ifndef U13T_PROTOCOL_H_
#define U13T_PROTOCOL_H_

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define U13T_FRAME_HEAD 0x7FU
#define U13T_MAX_LENGTH 0x7EU
#define U13T_MAX_PARAMETERS (U13T_MAX_LENGTH - 3U)

struct u13t_frame {
	uint8_t address;
	uint8_t command;
	uint8_t parameter_count;
	uint8_t parameters[U13T_MAX_PARAMETERS];
};

struct u13t_decoder {
	uint8_t bytes[1U + U13T_MAX_LENGTH];
	uint8_t used;
	uint8_t checksum;
	bool in_frame;
	bool escape;
};

size_t u13t_encode(uint8_t address, uint8_t command, const uint8_t *parameters,
		   size_t count, uint8_t *wire, size_t capacity);
void u13t_decoder_reset(struct u13t_decoder *decoder);
bool u13t_decoder_push(struct u13t_decoder *decoder, uint8_t byte,
		       struct u13t_frame *frame);

#endif
