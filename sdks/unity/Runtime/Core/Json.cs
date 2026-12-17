using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace MonaryoSdk
{
    /// <summary>
    /// Bağımlılıksız, küçük JSON çözücü/yazıcı. Unity'nin <c>JsonUtility</c>'si sözlük ve <c>null</c>
    /// değerleri desteklemediği için köprü ve API yanıtları bununla okunur.
    /// Nesneler <see cref="Dictionary{TKey,TValue}"/>, diziler <see cref="List{T}"/>, tamsayılar
    /// <see cref="long"/>, ondalıklı sayılar <see cref="double"/> olarak döner.
    /// </summary>
    internal static class Json
    {
        public static object Parse(string text)
        {
            if (text == null) throw new FormatException("JSON metni boş.");
            var parser = new Parser(text);
            var value = parser.ParseValue();
            parser.SkipWhitespace();
            if (!parser.AtEnd) throw new FormatException("JSON metninin sonunda beklenmeyen karakter var.");
            return value;
        }

        public static string Serialize(object value)
        {
            var builder = new StringBuilder();
            Write(builder, value);
            return builder.ToString();
        }

        private static void Write(StringBuilder builder, object value)
        {
            switch (value)
            {
                case null:
                    builder.Append("null");
                    break;
                case string text:
                    WriteString(builder, text);
                    break;
                case bool flag:
                    builder.Append(flag ? "true" : "false");
                    break;
                case IDictionary<string, object> map:
                    WriteObject(builder, map);
                    break;
                case IDictionary<string, string> stringMap:
                    var converted = new Dictionary<string, object>();
                    foreach (var pair in stringMap) converted[pair.Key] = pair.Value;
                    WriteObject(builder, converted);
                    break;
                case IEnumerable list:
                    builder.Append('[');
                    var first = true;
                    foreach (var item in list)
                    {
                        if (!first) builder.Append(',');
                        first = false;
                        Write(builder, item);
                    }
                    builder.Append(']');
                    break;
                case double number:
                    builder.Append(number.ToString("R", CultureInfo.InvariantCulture));
                    break;
                case float number:
                    builder.Append(number.ToString("R", CultureInfo.InvariantCulture));
                    break;
                case decimal number:
                    builder.Append(number.ToString(CultureInfo.InvariantCulture));
                    break;
                case IConvertible convertible:
                    builder.Append(convertible.ToString(CultureInfo.InvariantCulture));
                    break;
                default:
                    WriteString(builder, value.ToString());
                    break;
            }
        }

        private static void WriteObject(StringBuilder builder, IDictionary<string, object> map)
        {
            builder.Append('{');
            var first = true;
            foreach (var pair in map)
            {
                if (!first) builder.Append(',');
                first = false;
                WriteString(builder, pair.Key);
                builder.Append(':');
                Write(builder, pair.Value);
            }
            builder.Append('}');
        }

        private static void WriteString(StringBuilder builder, string text)
        {
            builder.Append('"');
            foreach (var c in text)
            {
                switch (c)
                {
                    case '"': builder.Append("\\\""); break;
                    case '\\': builder.Append("\\\\"); break;
                    case '\b': builder.Append("\\b"); break;
                    case '\f': builder.Append("\\f"); break;
                    case '\n': builder.Append("\\n"); break;
                    case '\r': builder.Append("\\r"); break;
                    case '\t': builder.Append("\\t"); break;
                    default:
                        if (c < 0x20) builder.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                        else builder.Append(c);
                        break;
                }
            }
            builder.Append('"');
        }

        private sealed class Parser
        {
            private const int MaxDepth = 64;
            private readonly string _text;
            private int _index;
            private int _depth;

            public Parser(string text)
            {
                _text = text;
            }

            public bool AtEnd => _index >= _text.Length;

            public void SkipWhitespace()
            {
                while (!AtEnd && char.IsWhiteSpace(_text[_index])) _index++;
            }

            public object ParseValue()
            {
                SkipWhitespace();
                if (AtEnd) throw Error("değer bekleniyordu");
                var c = _text[_index];
                switch (c)
                {
                    case '{': return ParseObject();
                    case '[': return ParseArray();
                    case '"': return ParseString();
                    case 't': Expect("true"); return true;
                    case 'f': Expect("false"); return false;
                    case 'n': Expect("null"); return null;
                    default:
                        if (c == '-' || (c >= '0' && c <= '9')) return ParseNumber();
                        throw Error($"beklenmeyen karakter '{c}'");
                }
            }

            private Dictionary<string, object> ParseObject()
            {
                Enter();
                var result = new Dictionary<string, object>();
                _index++; // {
                SkipWhitespace();
                if (!AtEnd && _text[_index] == '}')
                {
                    _index++;
                    _depth--;
                    return result;
                }
                while (true)
                {
                    SkipWhitespace();
                    if (AtEnd || _text[_index] != '"') throw Error("nesne anahtarı bekleniyordu");
                    var key = ParseString();
                    SkipWhitespace();
                    if (AtEnd || _text[_index] != ':') throw Error("':' bekleniyordu");
                    _index++;
                    result[key] = ParseValue();
                    SkipWhitespace();
                    if (AtEnd) throw Error("nesne kapanmadı");
                    if (_text[_index] == ',')
                    {
                        _index++;
                        continue;
                    }
                    if (_text[_index] == '}')
                    {
                        _index++;
                        _depth--;
                        return result;
                    }
                    throw Error("',' ya da '}' bekleniyordu");
                }
            }

            private List<object> ParseArray()
            {
                Enter();
                var result = new List<object>();
                _index++; // [
                SkipWhitespace();
                if (!AtEnd && _text[_index] == ']')
                {
                    _index++;
                    _depth--;
                    return result;
                }
                while (true)
                {
                    result.Add(ParseValue());
                    SkipWhitespace();
                    if (AtEnd) throw Error("dizi kapanmadı");
                    if (_text[_index] == ',')
                    {
                        _index++;
                        continue;
                    }
                    if (_text[_index] == ']')
                    {
                        _index++;
                        _depth--;
                        return result;
                    }
                    throw Error("',' ya da ']' bekleniyordu");
                }
            }

            private string ParseString()
            {
                _index++; // "
                var builder = new StringBuilder();
                while (true)
                {
                    if (AtEnd) throw Error("metin kapanmadı");
                    var c = _text[_index++];
                    if (c == '"') return builder.ToString();
                    if (c != '\\')
                    {
                        if (c < 0x20) throw Error("metinde kaçışsız denetim karakteri");
                        builder.Append(c);
                        continue;
                    }
                    if (AtEnd) throw Error("yarım kaçış dizisi");
                    var escape = _text[_index++];
                    switch (escape)
                    {
                        case '"': builder.Append('"'); break;
                        case '\\': builder.Append('\\'); break;
                        case '/': builder.Append('/'); break;
                        case 'b': builder.Append('\b'); break;
                        case 'f': builder.Append('\f'); break;
                        case 'n': builder.Append('\n'); break;
                        case 'r': builder.Append('\r'); break;
                        case 't': builder.Append('\t'); break;
                        case 'u':
                            if (_index + 4 > _text.Length) throw Error("yarım \\u kaçışı");
                            var hex = _text.Substring(_index, 4);
                            if (!int.TryParse(hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var code))
                                throw Error("geçersiz \\u kaçışı");
                            builder.Append((char)code);
                            _index += 4;
                            break;
                        default:
                            throw Error($"geçersiz kaçış '\\{escape}'");
                    }
                }
            }

            private object ParseNumber()
            {
                var start = _index;
                if (_text[_index] == '-') _index++;
                var isInteger = true;
                while (!AtEnd)
                {
                    var c = _text[_index];
                    if (c >= '0' && c <= '9')
                    {
                        _index++;
                    }
                    else if (c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-')
                    {
                        isInteger = false;
                        _index++;
                    }
                    else
                    {
                        break;
                    }
                }
                var token = _text.Substring(start, _index - start);
                if (isInteger && long.TryParse(token, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var integer))
                    return integer;
                if (double.TryParse(token, NumberStyles.Float, CultureInfo.InvariantCulture, out var number))
                    return number;
                throw Error($"geçersiz sayı '{token}'");
            }

            private void Expect(string literal)
            {
                if (string.CompareOrdinal(_text, _index, literal, 0, literal.Length) != 0) throw Error($"'{literal}' bekleniyordu");
                _index += literal.Length;
            }

            private void Enter()
            {
                if (++_depth > MaxDepth) throw Error("iç içe geçme sınırı aşıldı");
            }

            private FormatException Error(string message)
            {
                return new FormatException($"Geçersiz JSON ({_index}. karakter): {message}");
            }
        }
    }
}
