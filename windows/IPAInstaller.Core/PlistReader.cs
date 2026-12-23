using System.Buffers.Binary;
using System.Globalization;
using System.Text;
using System.Xml.Linq;

namespace IPAInstaller.Core;

/// <summary>
/// Чтение plist-файлов (XML и бинарный bplist00) без сторонних библиотек.
/// Возвращает Dictionary&lt;string, object?&gt;, List&lt;object?&gt;, string, long, double, bool, byte[].
/// </summary>
public static class PlistReader
{
    public static object? Parse(byte[] data)
    {
        if (data.Length >= 8 && Encoding.ASCII.GetString(data, 0, 8) == "bplist00")
            return ParseBinary(data);
        return ParseXml(Encoding.UTF8.GetString(data));
    }

    public static object? ParseXml(string xml)
    {
        var doc = XDocument.Parse(xml);
        var root = doc.Root;
        if (root == null) throw new FormatException("Пустой plist");
        if (root.Name.LocalName == "plist")
        {
            var child = root.Elements().FirstOrDefault();
            return child == null ? null : ParseXmlElement(child);
        }
        return ParseXmlElement(root);
    }

    private static object? ParseXmlElement(XElement element)
    {
        switch (element.Name.LocalName)
        {
            case "dict":
                var dict = new Dictionary<string, object?>();
                var children = element.Elements().ToList();
                for (var i = 0; i + 1 < children.Count; i += 2)
                {
                    if (children[i].Name.LocalName != "key") continue;
                    var key = children[i].Value;
                    dict[key] = ParseXmlElement(children[i + 1]);
                }
                return dict;
            case "array":
                return element.Elements().Select(ParseXmlElement).ToList();
            case "string":
            case "key":
                return element.Value;
            case "integer":
                var intText = element.Value.Trim();
                if (long.TryParse(intText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var l))
                    return l;
                return 0L;
            case "real":
                return double.TryParse(element.Value.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : 0d;
            case "true":
                return true;
            case "false":
                return false;
            case "data":
                return Convert.FromBase64String(element.Value.Trim());
            case "date":
                return DateTime.TryParse(element.Value.Trim(), CultureInfo.InvariantCulture,
                    DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var date) ? date : null;
            default:
                return element.Value;
        }
    }

    private static object? ParseBinary(byte[] data)
    {
        if (data.Length < 40) throw new FormatException("Повреждённый бинарный plist");
        var trailer = data.AsSpan(data.Length - 32, 32);
        var offsetIntSize = trailer[6];
        var objectRefSize = trailer[7];
        var numObjects = BinaryPrimitives.ReadUInt64BigEndian(trailer.Slice(8, 8));
        var topObject = BinaryPrimitives.ReadUInt64BigEndian(trailer.Slice(16, 8));
        var offsetTableOffset = BinaryPrimitives.ReadUInt64BigEndian(trailer.Slice(24, 8));
        if (offsetIntSize is < 1 or > 8 || objectRefSize is < 1 or > 8)
            throw new FormatException("Некорректный бинарный plist");
        if (numObjects == 0 || topObject >= numObjects)
            throw new FormatException("Некорректный бинарный plist");
        if (offsetTableOffset > (ulong)data.Length ||
            numObjects * offsetIntSize > (ulong)data.Length - offsetTableOffset)
            throw new FormatException("Некорректный бинарный plist");

        var parser = new BinaryPlistParser(data, offsetIntSize, objectRefSize, (long)offsetTableOffset, (long)numObjects);
        return parser.ParseObject((long)topObject, 0);
    }

    private sealed class BinaryPlistParser
    {
        private readonly byte[] _data;
        private readonly int _offsetIntSize;
        private readonly int _objectRefSize;
        private readonly long _offsetTableOffset;
        private readonly long _numObjects;

        public BinaryPlistParser(byte[] data, int offsetIntSize, int objectRefSize, long offsetTableOffset, long numObjects)
        {
            _data = data;
            _offsetIntSize = offsetIntSize;
            _objectRefSize = objectRefSize;
            _offsetTableOffset = offsetTableOffset;
            _numObjects = numObjects;
        }

        public object? ParseObject(long index, int depth)
        {
            if (depth > 512) throw new FormatException("Слишком глубокая вложенность plist");
            if (index < 0 || index >= _numObjects) throw new FormatException("Некорректная ссылка plist");
            var offset = (int)ReadOffset(index);
            if (offset < 0 || offset >= _data.Length) throw new FormatException("Некорректное смещение plist");
            var pos = offset;
            var marker = _data[pos++];
            var type = marker >> 4;
            var info = marker & 0x0F;
            switch (type)
            {
                case 0x0:
                    return info switch
                    {
                        0x8 => false,
                        0x9 => true,
                        _ => null,
                    };
                case 0x1:
                {
                    var size = 1 << info;
                    Ensure(pos, size);
                    long value = size == 8
                        ? BinaryPrimitives.ReadInt64BigEndian(_data.AsSpan(pos, 8))
                        : ReadUnsigned(pos, size);
                    return value;
                }
                case 0x2:
                {
                    var size = 1 << info;
                    Ensure(pos, size);
                    if (size == 4)
                        return (double)BitConverter.Int32BitsToSingle(BinaryPrimitives.ReadInt32BigEndian(_data.AsSpan(pos, 4)));
                    if (size == 8)
                        return BitConverter.Int64BitsToDouble(BinaryPrimitives.ReadInt64BigEndian(_data.AsSpan(pos, 8)));
                    throw new FormatException("Некорректный real в plist");
                }
                case 0x3:
                {
                    Ensure(pos, 8);
                    var seconds = BitConverter.Int64BitsToDouble(BinaryPrimitives.ReadInt64BigEndian(_data.AsSpan(pos, 8)));
                    return new DateTime(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(seconds);
                }
                case 0x4:
                {
                    var length = ReadLength(info, ref pos);
                    Ensure(pos, length);
                    var bytes = new byte[length];
                    Array.Copy(_data, pos, bytes, 0, length);
                    return bytes;
                }
                case 0x5:
                {
                    var length = ReadLength(info, ref pos);
                    Ensure(pos, length);
                    return Encoding.UTF8.GetString(_data, pos, length);
                }
                case 0x6:
                {
                    var length = ReadLength(info, ref pos);
                    Ensure(pos, length * 2);
                    return Encoding.BigEndianUnicode.GetString(_data, pos, length * 2);
                }
                case 0x8:
                {
                    var size = info + 1;
                    Ensure(pos, size);
                    return ReadUnsigned(pos, size);
                }
                case 0xA:
                case 0xC:
                {
                    var length = ReadLength(info, ref pos);
                    Ensure(pos, length * _objectRefSize);
                    var list = new List<object?>(length);
                    for (var i = 0; i < length; i++)
                    {
                        var objRef = ReadUnsigned(pos + i * _objectRefSize, _objectRefSize);
                        list.Add(ParseObject(objRef, depth + 1));
                    }
                    return list;
                }
                case 0xD:
                {
                    var length = ReadLength(info, ref pos);
                    Ensure(pos, length * _objectRefSize * 2);
                    var keys = new List<long>(length);
                    for (var i = 0; i < length; i++)
                        keys.Add(ReadUnsigned(pos + i * _objectRefSize, _objectRefSize));
                    var valuesPos = pos + length * _objectRefSize;
                    var dict = new Dictionary<string, object?>();
                    for (var i = 0; i < length; i++)
                    {
                        var keyObj = ParseObject(keys[i], depth + 1);
                        var key = keyObj as string ?? Convert.ToString(keyObj, CultureInfo.InvariantCulture) ?? "";
                        var valueRef = ReadUnsigned(valuesPos + i * _objectRefSize, _objectRefSize);
                        dict[key] = ParseObject(valueRef, depth + 1);
                    }
                    return dict;
                }
                default:
                    throw new FormatException($"Неподдерживаемый тип объекта plist: 0x{type:X}");
            }
        }

        private int ReadLength(int info, ref int pos)
        {
            if (info != 0x0F) return info;
            if (pos >= _data.Length) throw new FormatException("Повреждённый plist");
            var marker = _data[pos++];
            if ((marker >> 4) != 0x1) throw new FormatException("Некорректная длина в plist");
            var size = 1 << (marker & 0x0F);
            Ensure(pos, size);
            var length = ReadUnsigned(pos, size);
            pos += size;
            if (length < 0 || length > int.MaxValue) throw new FormatException("Слишком большой объект plist");
            return (int)length;
        }

        private ulong ReadOffset(long index)
        {
            var pos = (long)_offsetTableOffset + index * _offsetIntSize;
            if (pos < 0 || pos + _offsetIntSize > _data.Length) throw new FormatException("Повреждённая таблица смещений plist");
            return (ulong)ReadUnsigned((int)pos, _offsetIntSize);
        }

        private long ReadUnsigned(int pos, int size)
        {
            long value = 0;
            for (var i = 0; i < size; i++)
                value = (value << 8) | _data[pos + i];
            return value;
        }

        private void Ensure(int pos, int length)
        {
            if (length < 0 || pos < 0 || pos + length > _data.Length)
                throw new FormatException("Выход за пределы plist");
        }
    }
}
