# Enums

```crystal
enum Light
  Red
  Amber = 5
  Green
end

actor Main
  def self.new(env : Env)
    light = Light::Amber
    env.out <~ print("#{light} = #{light.value}")
    env.out <~ print("#{Light::Green} = #{Light::Green.value}")
  end
end
```

```text
Amber = 5
Green = 6
```

## Members

- A member is a capitalised name on its own line, optionally `= n` with an integer literal, which may be negative.
- Values start at 0; an unvalued member is one more than the one before.
- `value` is an `Int32`.
- `"#{light}"` prints the member's name.
- Refer to a member as `Light::Red`.
- The body holds members only: no methods, no `@[Flags]`, no base type.

An enum is a type, so it can be a parameter, a field or an array element:

```crystal
enum Light
  Red
  Green
end

class Signal
  @state : Light = Light::Red

  def ref flip
    @state = @state == Light::Red ? Light::Green : Light::Red
  end

  def state : Light
    @state
  end
end

actor Main
  def self.new(env : Env)
    signal = Signal.new
    signal.flip
    env.out <~ print("#{signal.state}")
    env.out <~ print("#{signal.state == Light::Green}")
  end
end
```

```text
Green
true
```

`==` and `!=` compare members. A member is read with `::`, never `.`. A local set from one, `state = State::Idle`, has the enum's type, so it can take another member later.

## Predicates

Every member has a predicate on all values of its enum, named in snake case with `?`: `Red` gives `red?`, `DarkGreen` gives `dark_green?`.

```crystal
enum Light
  Red
  Green
end

actor Main
  def self.new(env : Env)
    light = Light::Green
    env.out <~ print("#{light.red?} #{light.green?}")
  end
end
```

```text
false true
```

## `case`

```crystal
enum Light
  Red
  Amber
  Green
end

primitive Next
  def after(l : Light) : Light
    case l
    in .red?        then Light::Green
    in Light::Green then Light::Amber
    in .amber?      then Light::Red
    end
  end
end

actor Main
  def self.new(env : Env)
    env.out <~ print("#{Next.after(Light::Red)}")
  end
end
```

```text
Green
```

- `in Light::Red` and `in .red?` both match one member, as `when` does. `.red?` finds the enum in the package that has a member `Red`. It is an error when no enum, or two enums, have one: write `Light::Red`.
- `in` on every branch, instead of `when`, means the branches must cover every member, as in Crystal. Leave one out and the compiler says so. Write no `else`, and do not mix `in` and `when`.
- Use `x.red?` for a one-off question, `case` to handle every member.

## In error messages

Messages print a member the way you wrote it, `Light::Red`.
