module Sparkle
  # What the text of a string or character literal denotes.
  module Escapes
    STRING = {'a' => '\a', 'b' => '\b', 'e' => '\e', 'f' => '\f', 'n' => '\n', 'r' => '\r', 't' => '\t', 'v' => '\v', '\\' => '\\', '"' => '"'}

    CHAR = STRING.reject('"').merge({'\'' => '\'', '0' => '\0'})

    STRING_HEX = {'x' => 2, 'u' => 4, 'U' => 6}

    CHAR_HEX = {'x' => 2}

    # The text that `source`, from a string literal, stands for, or nil if an
    # escape in it is not one Pony has.
    def self.string(source : String) : String?
      return source unless source.includes?('\\')
      decode(source, STRING, STRING_HEX, false).try { |bytes| String.new(bytes) }
    end

    # The number that a character literal is: its bytes, the first the
    # highest. Nil if it has none, more than eight, or an escape Pony lacks.
    def self.char_value(source : String) : UInt64?
      bytes = decode(source, CHAR, CHAR_HEX, true) || return
      bytes.reduce(0_u64) { |value, byte| value << 8 | byte } unless bytes.empty? || bytes.size > 8
    end

    private def self.decode(source : String, table : Hash(Char, Char), hex_table : Hash(Char, Int32), nul : Bool) : Bytes?
      bytes = IO::Memory.new
      chars = Deque.new(source.chars)
      until chars.empty?
        char = chars.shift
        if char == '\\'
          return unless escape(chars, bytes, table, hex_table, nul)
        else
          bytes << char
        end
      end
      bytes.to_slice
    end

    # Reads what follows a backslash from `chars`; false if it is no escape.
    private def self.escape(chars : Deque(Char), bytes : IO::Memory, table : Hash(Char, Char), hex_table : Hash(Char, Int32), nul : Bool) : Bool
      char = chars.shift? || return false
      if simple = table[char]?
        bytes << simple
        return true
      end
      digits = hex_table[char]? || return false
      hex = Array.new(Math.min(digits, chars.size)) { chars.shift }.join
      code = hex.to_i?(16, prefix: false, underscore: false, whitespace: false)
      return false if code.nil? || hex.size < digits || (code == 0 && !nul) || code > 0x10FFFF || (0xD800..0xDFFF).includes?(code)
      char == 'x' ? bytes.write_byte(code.to_u8) : bytes << code.chr
      true
    end
  end
end
