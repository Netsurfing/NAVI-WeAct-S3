/* SPDX-License-Identifier: Apache-2.0 */

#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <u13t_text.h>

#define GBK_FIRST_LEAD 0x81U
#define GBK_LAST_LEAD 0xfeU
#define GBK_FIRST_TRAIL 0x40U
#define GBK_UNUSED_TRAIL 0x7fU
#define GBK_LAST_TRAIL 0xfeU
#define GBK_TRAILS 190U

static const uint16_t gbk_to_unicode[] = {
#include "u13t_gbk_table.inc"
};

_Static_assert(sizeof(gbk_to_unicode) / sizeof(gbk_to_unicode[0]) ==
	       (GBK_LAST_LEAD - GBK_FIRST_LEAD + 1U) * GBK_TRAILS, "Wrong GBK table length");

static const uint8_t text_blocks[] = {1, 2, 4, 5, 6, 8};
_Static_assert(sizeof(text_blocks) == U13T_TEXT_DATA_BLOCKS, "Wrong text block count");

static int decode_gbk(const uint8_t *data, size_t length, char *text)
{
	size_t cursor = 0;

	for (size_t i = 0; i < length; i++) {
		uint8_t lead = data[i];
		uint16_t codepoint;

		if ((lead >= 0x20U && lead <= 0x7eU) || lead == '\r' ||
		    lead == '\n' || lead == '\t') {
			text[cursor++] = (char)lead;
			continue;
		}
		if (lead < GBK_FIRST_LEAD || lead > GBK_LAST_LEAD || i + 1 == length) {
			return -EILSEQ;
		}

		uint8_t trail = data[++i];

		if (trail < GBK_FIRST_TRAIL || trail == GBK_UNUSED_TRAIL ||
		    trail > GBK_LAST_TRAIL) {
			return -EILSEQ;
		}
		size_t index = (lead - GBK_FIRST_LEAD) * GBK_TRAILS + trail - GBK_FIRST_TRAIL;

		if (trail > GBK_UNUSED_TRAIL) {
			index--;
		}
		codepoint = gbk_to_unicode[index];
		if (codepoint == 0U) {
			return -EILSEQ;
		}
		if (codepoint < 0x800U) {
			text[cursor++] = (char)(0xc0U | (codepoint >> 6));
		} else {
			text[cursor++] = (char)(0xe0U | (codepoint >> 12));
			text[cursor++] = (char)(0x80U | ((codepoint >> 6) & 0x3fU));
		}
		text[cursor++] = (char)(0x80U | (codepoint & 0x3fU));
	}
	text[cursor] = '\0';
	return (int)cursor;
}

static size_t content_length(const uint8_t *block)
{
	size_t length = U13T_BLOCK_SIZE;

	while (length > 0 && (block[length - 1] == 0U || block[length - 1] == 0xffU)) {
		length--;
	}
	return length;
}

int u13t_text_decode_block(const uint8_t data[U13T_BLOCK_SIZE],
			   char text[U13T_BLOCK_UTF8_CAPACITY])
{
	int result = decode_gbk(data, content_length(data), text);

	if (result < 0) {
		text[0] = '\0';
	}
	return result;
}

int u13t_text_decode(const struct u13t_block_result first[U13T_TEXT_SCAN_BLOCKS],
		     const struct u13t_block_result second[U13T_TEXT_SCAN_BLOCKS],
		     char text[U13T_TEXT_UTF8_CAPACITY])
{
	uint8_t payload[U13T_TEXT_DATA_BLOCKS * U13T_BLOCK_SIZE];
	size_t lengths[U13T_TEXT_DATA_BLOCKS];
	size_t length = 0;

	text[0] = '\0';
	for (size_t i = 0; i < sizeof(text_blocks); i++) {
		uint8_t index = text_blocks[i];
		const struct u13t_block_result *row = &first[index];
		const struct u13t_block_result *check = &second[index];

		if (row->status != 0 || check->status != 0) {
			return row->status != 0 ? row->status : check->status;
		}
		if (memcmp(row->data, check->data, U13T_BLOCK_SIZE) != 0) {
			return -EAGAIN;
		}

		size_t used = content_length(row->data);
		bool duplicate = false;

		for (size_t j = 0; j < i; j++) {
			if (lengths[j] == used &&
			    memcmp(first[text_blocks[j]].data, row->data, used) == 0) {
				duplicate = true;
				break;
			}
		}
		lengths[i] = used;
		if (!duplicate && used != 0U) {
			memcpy(payload + length, row->data, used);
			length += used;
		}
	}

	int result = decode_gbk(payload, length, text);

	if (result < 0) {
		text[0] = '\0';
	}
	return result;
}

