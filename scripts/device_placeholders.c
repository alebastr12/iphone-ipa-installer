/*
 * device_placeholders — запрашивает у iPhone/iPad список приложений через
 * installation_proxy Lookup с ShowPlaceholders=true и печатает результат
 * в виде XML plist. Нужен для поиска приложений, снятых iOS (offloaded).
 *
 * Использование:
 *   device_placeholders <udid> <network:0|1> <libimobiledevice.dylib> <libplist.dylib>
 *
 * Собирается скриптом scripts/build-app.sh и кладётся рядом с dylib в tools/,
 * чтобы @executable_path-зависимости libimobiledevice находились без правок.
 */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void *plist_t;
typedef void *idevice_t;
typedef void *instproxy_client_t;

typedef plist_t (*fn_plist_new_dict)(void);
typedef plist_t (*fn_plist_new_string)(const char *val);
typedef plist_t (*fn_plist_new_bool)(uint8_t val);
typedef void (*fn_plist_dict_set_item)(plist_t node, const char *key, plist_t item);
typedef void (*fn_plist_free)(plist_t plist);
typedef void (*fn_plist_mem_free)(void *ptr);
typedef int (*fn_plist_to_xml)(plist_t plist, char **xml, uint32_t *length);
typedef int (*fn_idevice_new_with_options)(idevice_t *device, const char *udid, int options);
typedef void (*fn_idevice_free)(idevice_t device);
typedef int (*fn_instproxy_client_start_service)(idevice_t device, instproxy_client_t *client, const char *label);
typedef void (*fn_instproxy_client_free)(instproxy_client_t client);
typedef int (*fn_instproxy_lookup)(instproxy_client_t client, const char **appids, plist_t options, plist_t *result);

static void *load_library(const char *path) {
    void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!handle && path[0] != '/') {
        handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    }
    return handle;
}

static void *load_symbol(void *handle, const char *name) {
    return dlsym(handle, name);
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "usage: %s <udid> <network:0|1> <libimobiledevice> <libplist>\n", argv[0]);
        return 2;
    }
    const char *udid = argv[1];
    int network = atoi(argv[2]);
    const char *idevice_lib = argv[3];
    const char *plist_lib = argv[4];

    void *plist_handle = load_library(plist_lib);
    if (!plist_handle) {
        fprintf(stderr, "Не удалось загрузить libplist: %s\n", dlerror());
        return 3;
    }
    void *idevice_handle = load_library(idevice_lib);
    if (!idevice_handle) {
        fprintf(stderr, "Не удалось загрузить libimobiledevice: %s\n", dlerror());
        dlclose(plist_handle);
        return 3;
    }

    fn_plist_new_dict p_new_dict = (fn_plist_new_dict)load_symbol(plist_handle, "plist_new_dict");
    fn_plist_new_string p_new_string = (fn_plist_new_string)load_symbol(plist_handle, "plist_new_string");
    fn_plist_new_bool p_new_bool = (fn_plist_new_bool)load_symbol(plist_handle, "plist_new_bool");
    fn_plist_dict_set_item p_dict_set = (fn_plist_dict_set_item)load_symbol(plist_handle, "plist_dict_set_item");
    fn_plist_free p_free = (fn_plist_free)load_symbol(plist_handle, "plist_free");
    fn_plist_mem_free p_mem_free = (fn_plist_mem_free)load_symbol(plist_handle, "plist_mem_free");
    fn_plist_to_xml p_to_xml = (fn_plist_to_xml)load_symbol(plist_handle, "plist_to_xml");

    fn_idevice_new_with_options i_new = (fn_idevice_new_with_options)load_symbol(idevice_handle, "idevice_new_with_options");
    fn_idevice_free i_free = (fn_idevice_free)load_symbol(idevice_handle, "idevice_free");
    fn_instproxy_client_start_service ip_start = (fn_instproxy_client_start_service)load_symbol(idevice_handle, "instproxy_client_start_service");
    fn_instproxy_client_free ip_free = (fn_instproxy_client_free)load_symbol(idevice_handle, "instproxy_client_free");
    fn_instproxy_lookup ip_lookup = (fn_instproxy_lookup)load_symbol(idevice_handle, "instproxy_lookup");

    if (!p_new_dict || !p_new_string || !p_new_bool || !p_dict_set || !p_free || !p_mem_free || !p_to_xml ||
        !i_new || !i_free || !ip_start || !ip_free || !ip_lookup) {
        fprintf(stderr, "В загруженных библиотеках нет нужных функций\n");
        dlclose(idevice_handle);
        dlclose(plist_handle);
        return 3;
    }

    int options = network ? 4 /* IDEVICE_LOOKUP_NETWORK */ : 2 /* IDEVICE_LOOKUP_USBMUX */;
    idevice_t device = NULL;
    int rc = i_new(&device, udid, options);
    if (rc != 0 || !device) {
        fprintf(stderr, "Не удалось открыть устройство (код %d)\n", rc);
        dlclose(idevice_handle);
        dlclose(plist_handle);
        return 4;
    }

    instproxy_client_t client = NULL;
    rc = ip_start(device, &client, "IPAInstaller");
    if (rc != 0 || !client) {
        fprintf(stderr, "Не удалось подключиться к installation_proxy (код %d)\n", rc);
        i_free(device);
        dlclose(idevice_handle);
        dlclose(plist_handle);
        return 5;
    }

    plist_t client_options = p_new_dict();
    p_dict_set(client_options, "ApplicationType", p_new_string("User"));
    p_dict_set(client_options, "ShowPlaceholders", p_new_bool(1));

    plist_t result = NULL;
    rc = ip_lookup(client, NULL, client_options, &result);
    p_free(client_options);
    if (rc != 0 || !result) {
        fprintf(stderr, "Не удалось получить список приложений (код %d)\n", rc);
        ip_free(client);
        i_free(device);
        dlclose(idevice_handle);
        dlclose(plist_handle);
        return 6;
    }

    char *xml = NULL;
    uint32_t xml_len = 0;
    rc = p_to_xml(result, &xml, &xml_len);
    p_free(result);
    if (rc != 0 || !xml) {
        fprintf(stderr, "Не удалось сериализовать ответ (код %d)\n", rc);
        ip_free(client);
        i_free(device);
        dlclose(idevice_handle);
        dlclose(plist_handle);
        return 7;
    }
    fwrite(xml, 1, xml_len, stdout);
    p_mem_free(xml);

    ip_free(client);
    i_free(device);
    dlclose(idevice_handle);
    dlclose(plist_handle);
    return 0;
}
