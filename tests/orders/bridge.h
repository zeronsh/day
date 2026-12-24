#include <stdint.h>

typedef struct bridge_to {
	uint64_t (*load)(uint64_t at, uint32_t size, uint32_t order);
	void (*store)(uint64_t at, uint32_t size, uint32_t order, uint64_t value);
	uint64_t (*change)(uint64_t at, uint32_t size, uint32_t order, uint32_t what, uint64_t value);
	uint64_t (*replace)(uint64_t at, uint32_t size, uint32_t order, uint64_t expected, uint64_t value);
	void (*fence)(uint32_t order);
	void (*reads)(uint64_t at, uint64_t bytes);
	void (*writes)(uint64_t at, uint64_t bytes);
	void (*wait)(uint64_t at, uint32_t expected, uint64_t nanos);
	void (*wake)(uint64_t at, uint64_t count);
	uint64_t (*clock)(void);
	void (*aside)(void);
} bridge_to;
extern bridge_to bridge;
