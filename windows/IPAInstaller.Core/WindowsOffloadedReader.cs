using System.Runtime.InteropServices;
using System.Text;

namespace IPAInstaller.Core;

public sealed class OffloadedAppsException : Exception
{
    public OffloadedAppsException(string message) : base(message) { }
}

/// <summary>
/// Запрос списка снятых iOS приложений (offload) через libimobiledevice:
/// installation_proxy Lookup с ShowPlaceholders=true. Работает на Windows,
/// использует DLL из папки tools рядом с ipatool/ideviceinstaller.
/// </summary>
public static class WindowsOffloadedReader
{
    private static readonly object Gate = new();
    private static string? _loadedDirectory;
    private static NativeFunctions? _functions;

    public static List<OffloadedApp> Read(string toolsDirectory, string udid, DeviceTransport transport)
    {
        if (!OperatingSystem.IsWindows())
            throw new OffloadedAppsException("Запрос снятых приложений поддерживается только в Windows-версии");
        var functions = LoadFunctions(toolsDirectory);
        var previousEnv = Environment.GetEnvironmentVariable("USBMUXD_SOCKET_ADDRESS");
        try
        {
            if (DeviceService.ProbeNetmuxd())
                Environment.SetEnvironmentVariable("USBMUXD_SOCKET_ADDRESS", "127.0.0.1:27016");
            return ReadWith(functions, udid, transport);
        }
        finally
        {
            Environment.SetEnvironmentVariable("USBMUXD_SOCKET_ADDRESS", previousEnv);
        }
    }

    /// Проверка маршалинга libplist без устройства: собирает ClientOptions и возвращает XML.
    public static string SelfTestPlistXml(string toolsDirectory)
    {
        if (!OperatingSystem.IsWindows())
            throw new OffloadedAppsException("Проверка доступна только в Windows-версии");
        var f = LoadFunctions(toolsDirectory);
        IntPtr options = IntPtr.Zero;
        try
        {
            options = f.PlistNewDict();
            f.PlistDictSetItem(options, "ApplicationType", f.PlistNewString("User"));
            f.PlistDictSetItem(options, "ShowPlaceholders", f.PlistNewBool(1));
            var rc = f.PlistToXml(options, out var xmlPtr, out var xmlLength);
            if (rc != 0 || xmlPtr == IntPtr.Zero)
                throw new OffloadedAppsException($"Не удалось сериализовать plist (код {rc})");
            try
            {
                var bytes = new byte[xmlLength];
                Marshal.Copy(xmlPtr, bytes, 0, checked((int)xmlLength));
                return Encoding.UTF8.GetString(bytes);
            }
            finally
            {
                f.MemoryFree(xmlPtr);
            }
        }
        finally
        {
            if (options != IntPtr.Zero) f.PlistFree(options);
        }
    }

    private static List<OffloadedApp> ReadWith(NativeFunctions f, string udid, DeviceTransport transport)
    {
        var options = transport == DeviceTransport.Network ? 4 : 2; // IDEVICE_LOOKUP_NETWORK / USBMUX
        IntPtr device = IntPtr.Zero;
        IntPtr client = IntPtr.Zero;
        IntPtr clientOptions = IntPtr.Zero;
        IntPtr result = IntPtr.Zero;
        try
        {
            var rc = f.IdeviceNewWithOptions(out device, udid, options);
            if (rc != 0 || device == IntPtr.Zero)
                throw new OffloadedAppsException($"Не удалось открыть устройство (код {rc})");
            rc = f.InstproxyClientStartService(device, out client, "IPAInstaller");
            if (rc != 0 || client == IntPtr.Zero)
                throw new OffloadedAppsException($"Не удалось подключиться к installation_proxy (код {rc})");

            clientOptions = f.PlistNewDict();
            f.PlistDictSetItem(clientOptions, "ApplicationType", f.PlistNewString("User"));
            f.PlistDictSetItem(clientOptions, "ShowPlaceholders", f.PlistNewBool(1));
            rc = f.InstproxyLookup(client, IntPtr.Zero, clientOptions, out result);
            if (rc != 0 || result == IntPtr.Zero)
                throw new OffloadedAppsException($"Не удалось получить список приложений (код {rc})");

            rc = f.PlistToXml(result, out var xmlPtr, out var xmlLength);
            if (rc != 0 || xmlPtr == IntPtr.Zero)
                throw new OffloadedAppsException($"Не удалось разобрать ответ (код {rc})");
            try
            {
                var bytes = new byte[xmlLength];
                Marshal.Copy(xmlPtr, bytes, 0, checked((int)xmlLength));
                return OffloadedAppsParser.ParseXml(Encoding.UTF8.GetString(bytes));
            }
            finally
            {
                f.MemoryFree(xmlPtr);
            }
        }
        finally
        {
            if (result != IntPtr.Zero) f.PlistFree(result);
            if (clientOptions != IntPtr.Zero) f.PlistFree(clientOptions);
            if (client != IntPtr.Zero) f.InstproxyClientFree(client);
            if (device != IntPtr.Zero) f.IdeviceFree(device);
        }
    }

    private static NativeFunctions LoadFunctions(string toolsDirectory)
    {
        lock (Gate)
        {
            var full = Path.GetFullPath(toolsDirectory);
            if (_functions != null && string.Equals(_loadedDirectory, full, StringComparison.OrdinalIgnoreCase))
                return _functions;
            if (!Directory.Exists(full))
                throw new OffloadedAppsException($"Папка инструментов не найдена: {full}");
            SetDllDirectory(full);
            try
            {
                var plistPath = Path.Combine(full, "libplist-2.0.dll");
                var idevicePath = Path.Combine(full, "libimobiledevice-1.0.dll");
                if (!File.Exists(plistPath) || !File.Exists(idevicePath))
                    throw new OffloadedAppsException("В папке tools нет libplist/libimobiledevice");
                var plist = NativeLibrary.Load(plistPath);
                var idevice = NativeLibrary.Load(idevicePath);
                NativeFunctions? funcs = null;
                try
                {
                    funcs = new NativeFunctions(plist, idevice);
                    funcs.Validate();
                }
                catch
                {
                    NativeLibrary.Free(plist);
                    NativeLibrary.Free(idevice);
                    throw;
                }
                _loadedDirectory = full;
                _functions = funcs;
                return funcs;
            }
            catch (OffloadedAppsException)
            {
                throw;
            }
            catch (Exception ex)
            {
                throw new OffloadedAppsException($"Не удалось загрузить библиотеки устройств: {ex.Message}");
            }
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool SetDllDirectory(string lpPathName);

    internal sealed class NativeFunctions
    {
        internal delegate IntPtr NewDictDelegate();
        internal delegate IntPtr NewStringDelegate([MarshalAs(UnmanagedType.LPUTF8Str)] string value);
        internal delegate IntPtr NewBoolDelegate(byte value);
        internal delegate void DictSetItemDelegate(IntPtr dict, [MarshalAs(UnmanagedType.LPUTF8Str)] string key, IntPtr item);
        internal delegate void PlistFreeDelegate(IntPtr plist);
        internal delegate void MemoryFreeDelegate(IntPtr ptr);
        internal delegate int PlistToXmlDelegate(IntPtr plist, out IntPtr xml, out uint length);
        internal delegate int IdeviceNewWithOptionsDelegate(out IntPtr device, [MarshalAs(UnmanagedType.LPUTF8Str)] string udid, int options);
        internal delegate void IdeviceFreeDelegate(IntPtr device);
        internal delegate int InstproxyClientStartServiceDelegate(IntPtr device, out IntPtr client, [MarshalAs(UnmanagedType.LPUTF8Str)] string label);
        internal delegate void InstproxyClientFreeDelegate(IntPtr client);
        internal delegate int InstproxyLookupDelegate(IntPtr client, IntPtr appIds, IntPtr options, out IntPtr result);

        public NewDictDelegate PlistNewDict { get; }
        public NewStringDelegate PlistNewString { get; }
        public NewBoolDelegate PlistNewBool { get; }
        public DictSetItemDelegate PlistDictSetItem { get; }
        public PlistFreeDelegate PlistFree { get; }
        public MemoryFreeDelegate MemoryFree { get; }
        public PlistToXmlDelegate PlistToXml { get; }
        public IdeviceNewWithOptionsDelegate IdeviceNewWithOptions { get; }
        public IdeviceFreeDelegate IdeviceFree { get; }
        public InstproxyClientStartServiceDelegate InstproxyClientStartService { get; }
        public InstproxyClientFreeDelegate InstproxyClientFree { get; }
        public InstproxyLookupDelegate InstproxyLookup { get; }

        public NativeFunctions(IntPtr plistLib, IntPtr ideviceLib)
        {
            PlistNewDict = Bind<NewDictDelegate>(plistLib, "plist_new_dict");
            PlistNewString = Bind<NewStringDelegate>(plistLib, "plist_new_string");
            PlistNewBool = Bind<NewBoolDelegate>(plistLib, "plist_new_bool");
            PlistDictSetItem = Bind<DictSetItemDelegate>(plistLib, "plist_dict_set_item");
            PlistFree = Bind<PlistFreeDelegate>(plistLib, "plist_free");
            MemoryFree = Bind<MemoryFreeDelegate>(plistLib, "plist_mem_free");
            PlistToXml = Bind<PlistToXmlDelegate>(plistLib, "plist_to_xml");
            IdeviceNewWithOptions = Bind<IdeviceNewWithOptionsDelegate>(ideviceLib, "idevice_new_with_options");
            IdeviceFree = Bind<IdeviceFreeDelegate>(ideviceLib, "idevice_free");
            InstproxyClientStartService = Bind<InstproxyClientStartServiceDelegate>(ideviceLib, "instproxy_client_start_service");
            InstproxyClientFree = Bind<InstproxyClientFreeDelegate>(ideviceLib, "instproxy_client_free");
            InstproxyLookup = Bind<InstproxyLookupDelegate>(ideviceLib, "instproxy_lookup");
        }

        public void Validate() { }

        private static T Bind<T>(IntPtr library, string name) where T : Delegate
        {
            if (!NativeLibrary.TryGetExport(library, name, out var symbol))
                throw new OffloadedAppsException($"В библиотеке нет функции {name}");
            return Marshal.GetDelegateForFunctionPointer<T>(symbol);
        }
    }
}
