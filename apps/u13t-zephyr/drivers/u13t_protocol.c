#include "u13t_protocol.h"

#include <string.h>

size_t u13t_encode(uint8_t address, uint8_t command, const uint8_t *parameters,
		   size_t count, uint8_t *wire, size_t capacity)
{
	size_t size = count + 5U;

	if (count > U13T_MAX_PARAMETERS || (count != 0 && parameters == NULL)) {
		return 0;
	}
	for (size_t i = 0; i < count; i++) {
		if (parameters[i] == U13T_FRAME_HEAD) {
			size++;
		}
	}
	if (size > capacity) {
		return 0;
	}

	uint8_t length = (uint8_t)(count + 3U);
	uint8_t checksum = length ^ address ^ command;
	size_t cursor = 4;

	wire[0] = U13T_FRAME_HEAD;
	wire[1] = length;
	wire[2] = address;
	wire[3] = command;
	for (size_t i = 0; i < count; i++) {
		uint8_t value = parameters[i];

		wire[cursor++] = value;
		if (value == U13T_FRAME_HEAD) {
			wire[cursor++] = value;
		}
		checksum ^= value;
	}
	wire[cursor++] = checksum;
	return cursor;
}

void u13t_decoder_reset(struct u13t_decoder *decoder)
{
	decoder->used = 0;
	decoder->checksum = 0;
	decoder->in_frame = false;
	decoder->escape = false;
}

static void read_length(struct u13t_decoder *decoder, uint8_t length)
{
	if (length == U13T_FRAME_HEAD) {
		return;
	}
	if (length < 3U || length > U13T_MAX_LENGTH) {
		u13t_decoder_reset(decoder);
		return;
	}
	decoder->bytes[0] = length;
	decoder->used = 1;
	decoder->checksum = length;
}

bool u13t_decoder_push(struct u13t_decoder *decoder, uint8_t byte, struct u13t_frame *frame)
{
	if (!decoder->in_frame) {
		decoder->in_frame = byte == U13T_FRAME_HEAD;
		return false;
	}
	if (decoder->used == 0) {
		read_length(decoder, byte);
		return false;
	}

	uint8_t length = decoder->bytes[0];

	/* A pair of 7F bytes encodes one literal 7F in the parameters. */
	if (decoder->escape) {
		decoder->escape = false;
		if (byte != U13T_FRAME_HEAD) {
			/* A single 7F in the parameters starts a new frame. */
			decoder->used = 0;
			read_length(decoder, byte);
			return false;
		}
	} else if (decoder->used >= 3U && decoder->used < length && byte == U13T_FRAME_HEAD) {
		decoder->escape = true;
		return false;
	}

	if (decoder->used < length) {
		decoder->bytes[decoder->used++] = byte;
		decoder->checksum ^= byte;
		return false;
	}

	if (byte != decoder->checksum) {
		u13t_decoder_reset(decoder);
		/* The checksum byte can be the next frame head after a truncated packet. */
		decoder->in_frame = byte == U13T_FRAME_HEAD;
		return false;
	}

	frame->address = decoder->bytes[1];
	frame->command = decoder->bytes[2];
	frame->parameter_count = length - 3U;
	memcpy(frame->parameters, &decoder->bytes[3], frame->parameter_count);
	u13t_decoder_reset(decoder);
	return true;
}
