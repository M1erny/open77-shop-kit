// A Vulkan layer that keeps calibrated host timestamps from running ahead of the host clock.
// Why: Unreal 5.9 preview 2 on Linux checks that the host time the driver returns for a GPU/CPU clock calibration
// (vkGetCalibratedTimestampsEXT, CLOCK_MONOTONIC) is not ahead of its own clock read just after (VulkanDevice.cpp:1726,
// checkf). With Mesa's Intel driver it sometimes is, by about 0.1 ms, and the engine crashes (SIGSEGV after "New
// calibration timestamp ahead of current time"). Hiding the extension is no way out: the engine's SM6 profile
// requires it. So the layer reads CLOCK_MONOTONIC (or _RAW) right after the driver's call and never returns a host
// timestamp later than that. GPU/CPU correlation moves by at most that fraction of a millisecond; rendering is
// unaffected.
// Built by engines/unreal/shop.sh on first use; enabled only for the engine's process (implicit layer,
// SHOPKIT_CALIBRATED_TS_FIX=1). Linux only: Windows drivers do not need it.
#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>
#include <string.h>
#include <time.h>

#define EXPORT __attribute__((visibility("default")))

static PFN_vkGetInstanceProcAddr next_gipa;
static PFN_vkGetDeviceProcAddr next_gdpa;
static PFN_vkGetCalibratedTimestampsKHR next_ext, next_khr;

static VKAPI_ATTR VkResult VKAPI_CALL shopkit_CreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *alloc, VkInstance *instance)
{
	VkLayerInstanceCreateInfo *link = (VkLayerInstanceCreateInfo *)info->pNext;
	while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO))
		link = (VkLayerInstanceCreateInfo *)link->pNext;
	if (!link)
		return VK_ERROR_INITIALIZATION_FAILED;
	PFN_vkGetInstanceProcAddr gipa = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
	link->u.pLayerInfo = link->u.pLayerInfo->pNext;
	PFN_vkCreateInstance create = (PFN_vkCreateInstance)gipa(VK_NULL_HANDLE, "vkCreateInstance");
	VkResult result = create(info, alloc, instance);
	if (result == VK_SUCCESS)
		next_gipa = gipa;
	return result;
}

static VKAPI_ATTR VkResult VKAPI_CALL shopkit_CreateDevice(VkPhysicalDevice gpu, const VkDeviceCreateInfo *info, const VkAllocationCallbacks *alloc, VkDevice *device)
{
	VkLayerDeviceCreateInfo *link = (VkLayerDeviceCreateInfo *)info->pNext;
	while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO))
		link = (VkLayerDeviceCreateInfo *)link->pNext;
	if (!link)
		return VK_ERROR_INITIALIZATION_FAILED;
	PFN_vkGetInstanceProcAddr gipa = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
	PFN_vkGetDeviceProcAddr gdpa = link->u.pLayerInfo->pfnNextGetDeviceProcAddr;
	link->u.pLayerInfo = link->u.pLayerInfo->pNext;
	PFN_vkCreateDevice create = (PFN_vkCreateDevice)gipa(VK_NULL_HANDLE, "vkCreateDevice");
	VkResult result = create(gpu, info, alloc, device);
	if (result == VK_SUCCESS) {
		next_gdpa = gdpa;
		next_ext = (PFN_vkGetCalibratedTimestampsKHR)gdpa(*device, "vkGetCalibratedTimestampsEXT");
		next_khr = (PFN_vkGetCalibratedTimestampsKHR)gdpa(*device, "vkGetCalibratedTimestampsKHR");
	}
	return result;
}

static void clamp(uint32_t count, const VkCalibratedTimestampInfoKHR *infos, uint64_t *stamps)
{
	for (uint32_t i = 0; i < count; ++i) {
		clockid_t id;
		if (infos[i].timeDomain == VK_TIME_DOMAIN_CLOCK_MONOTONIC_KHR)
			id = CLOCK_MONOTONIC;
		else if (infos[i].timeDomain == VK_TIME_DOMAIN_CLOCK_MONOTONIC_RAW_KHR)
			id = CLOCK_MONOTONIC_RAW;
		else
			continue;
		struct timespec ts;
		if (clock_gettime(id, &ts) != 0)
			continue;
		uint64_t now = (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
		if (stamps[i] > now)
			stamps[i] = now;
	}
}

static VKAPI_ATTR VkResult VKAPI_CALL shopkit_GetCalibratedTimestampsEXT(VkDevice device, uint32_t count, const VkCalibratedTimestampInfoKHR *infos, uint64_t *stamps, uint64_t *deviation)
{
	VkResult result = next_ext(device, count, infos, stamps, deviation);
	if (result == VK_SUCCESS)
		clamp(count, infos, stamps);
	return result;
}

static VKAPI_ATTR VkResult VKAPI_CALL shopkit_GetCalibratedTimestampsKHR(VkDevice device, uint32_t count, const VkCalibratedTimestampInfoKHR *infos, uint64_t *stamps, uint64_t *deviation)
{
	VkResult result = next_khr(device, count, infos, stamps, deviation);
	if (result == VK_SUCCESS)
		clamp(count, infos, stamps);
	return result;
}

static PFN_vkVoidFunction intercept(const char *name)
{
	if (strcmp(name, "vkGetCalibratedTimestampsEXT") == 0)
		return next_ext ? (PFN_vkVoidFunction)shopkit_GetCalibratedTimestampsEXT : NULL;
	if (strcmp(name, "vkGetCalibratedTimestampsKHR") == 0)
		return next_khr ? (PFN_vkVoidFunction)shopkit_GetCalibratedTimestampsKHR : NULL;
	return NULL;
}

EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetDeviceProcAddr(VkDevice device, const char *name)
{
	if (strcmp(name, "vkGetDeviceProcAddr") == 0)
		return (PFN_vkVoidFunction)vkGetDeviceProcAddr;
	PFN_vkVoidFunction mine = intercept(name);
	if (mine)
		return mine;
	return next_gdpa ? next_gdpa(device, name) : NULL;
}

EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char *name)
{
	if (strcmp(name, "vkGetInstanceProcAddr") == 0)
		return (PFN_vkVoidFunction)vkGetInstanceProcAddr;
	if (strcmp(name, "vkCreateInstance") == 0)
		return (PFN_vkVoidFunction)shopkit_CreateInstance;
	if (strcmp(name, "vkCreateDevice") == 0)
		return (PFN_vkVoidFunction)shopkit_CreateDevice;
	if (strcmp(name, "vkGetDeviceProcAddr") == 0)
		return (PFN_vkVoidFunction)vkGetDeviceProcAddr;
	PFN_vkVoidFunction mine = intercept(name);
	if (mine)
		return mine;
	return next_gipa ? next_gipa(instance, name) : NULL;
}
