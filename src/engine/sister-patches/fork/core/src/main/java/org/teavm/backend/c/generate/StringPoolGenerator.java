/*
 *  Copyright 2018 Alexey Andreev.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */
package org.teavm.backend.c.generate;

import java.util.List;
import org.teavm.model.ValueType;
import org.teavm.runtime.RuntimeObject;

public class StringPoolGenerator {
    private GenerationContext context;
    private String poolVariable;

    public StringPoolGenerator(GenerationContext context, String poolVariable) {
        this.context = context;
        this.poolVariable = poolVariable;
    }

    public void generate(CodeWriter writer) {
        List<? extends String> strings = context.getStringPool().getStrings();
        writer.println("TeaVM_String* " + poolVariable + "[" + strings.size() + "] = {").indent();
        for (int i = 0; i < strings.size(); ++i) {
            String s = strings.get(i);
            if (s == null) {
                writer.println("TEAVM_NULL_STRING");
            } else {
                boolean codes = hasBadCharacters(s);
                String macroName = codes ? "TEAVM_STRING_FROM_CODES" : "TEAVM_STRING";
                writer.print(macroName + "(" + s.length() + ", " + s.hashCode() + ",");
                if (codes) {
                    generateNumericStringLiteral(writer, s);
                } else {
                    writer.print("u");
                    generateSimpleStringLiteral(writer, s, true);
                }
                writer.print(")");
            }

            writer.print(i < strings.size() - 1 ? "," : " ");
            writer.print(" // string #" + i);
            writer.println();
        }
        writer.outdent().println("};");
    }

    public void generateStringPoolHeaders(CodeWriter writer, IncludeManager includes) {
        includes.includeClass("java.lang.String");
        String stringClassName = context.getNames().forClassInstance(ValueType.object("java.lang.String"));
        writer.print("int32_t stringHeader = TEAVM_PACK_CLASS(&" + stringClassName + ") | ");
        CodeGeneratorUtil.writeIntValue(writer, RuntimeObject.GC_MARKED);
        writer.println(";");

        int size = context.getStringPool().getStrings().size();
        writer.println("for (int i = 0; i < " + size + "; ++i) {").indent();
        writer.println("TeaVM_String *s = " + poolVariable + "[i];");
        writer.println("if (s != NULL) {").indent();
        writer.println("s = teavm_registerString(s);");
        writer.println("((TeaVM_Object*) s)->header = stringHeader;");
        writer.println(poolVariable + "[i] = s;");
        writer.outdent().println("}");
        writer.outdent().println("}");
    }

    private boolean hasBadCharacters(String string) {
        for (int i = 0; i < string.length(); ++i) {
            char c = string.charAt(i);
            if (c == 0 || Character.isSurrogate(c)) {
                return true;
            }
        }
        return false;
    }

    public static void generateSimpleStringLiteral(CodeWriter writer, String string) {
        generateSimpleStringLiteral(writer, string, false);
    }

    // utf16: the literal carries the u prefix (the string pool), so each escape is one char16_t unit
    public static void generateSimpleStringLiteral(CodeWriter writer, String string, boolean utf16) {
        if (string.isEmpty()) {
            writer.print("\"\"");
            return;
        }

        int chunkSize = 256;
        for (int i = 0; i < string.length(); i += chunkSize) {
            if (i > 0) {
                writer.println();
            }
            int last = Math.min(i + chunkSize, string.length());
            writer.print("\"");

            for (int j = i; j < last; ++j) {
                char c = string.charAt(j);
                switch (c) {
                    case '\\':
                        writer.print("\\\\");
                        break;
                    case '"':
                        writer.print("\\\"");
                        break;
                    case '\r':
                        writer.print("\\r");
                        break;
                    case '\n':
                        writer.print("\\n");
                        break;
                    case '\t':
                        writer.print("\\t");
                        break;
                    case '?':
                        writer.print("\\?");
                        break;
                    default:
                        if (c < 32) {
                            writer.print("\\0" + Character.forDigit(c >> 3, 8) + Character.forDigit(c & 0x7, 8));
                        } else if (c > 127 && c < 0xA0) {
                            // spike patch (docs/chicory-selfhost/STATUS.md, native runner): C11 6.4.3 forbids a
                            // universal character name below U+00A0 (gcc refuses each: "is not a valid universal
                            // character"). U+0080..U+009F are written as a three-digit octal escape instead: in a
                            // u"" literal that is the one char16_t unit; in a narrow literal, the character's UTF-8
                            // bytes (C2 80..C2 9F), the bytes the UCN form becomes under a UTF-8 execution charset.
                            writer.print(utf16 ? "\\" + Integer.toOctalString(c)
                                    : "\\302\\" + Integer.toOctalString(c));
                        } else if (c > 127) {
                            writer.print("\\u"
                                    + Character.forDigit(c >> 12, 16)
                                    + Character.forDigit((c >> 8) & 15, 16)
                                    + Character.forDigit((c >> 4) & 15, 16)
                                    + Character.forDigit(c & 15, 16));
                        } else {
                            writer.print(String.valueOf(c));
                        }
                        break;
                }
            }

            writer.print("\"");
        }
    }

    private void generateNumericStringLiteral(CodeWriter writer, String string) {
        for (int i = 0; i < string.length(); ++i) {
            if (i > 0) {
                writer.print(", ");
            }
            int c = string.charAt(i);
            writer.print(Integer.toString(c));
        }
    }
}
