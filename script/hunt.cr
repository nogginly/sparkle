# Hunts for false proofs in random programs:
#   hunt SPARKLE DIR FIRST COUNT
require "../src/hunt/hunter"

abort "usage: hunt SPARKLE DIR FIRST COUNT" unless ARGV.size == 4
hunter = Sparkle::Hunt::Hunter.new(File.expand_path(ARGV[0]), ARGV[1])
proved = stops = runs = broken = 0
count = ARGV[3].to_i
STDOUT.sync = true
count.times do |i|
  seed = ARGV[2].to_i + i
  result = begin
    hunter.hunt(seed)
  rescue ex
    puts "seed #{seed}: #{ex.message}"
    broken += 1
    next
  end
  proved += result.proved
  stops += result.stops
  runs += result.runs
  broken += 1 unless result.found.empty?
  result.found.each { |each| puts "seed #{seed}: #{each}" }
end
puts "#{count} programs, #{proved} checks proved, #{runs} runs, #{stops} stopped at a check, #{broken} programs to look at"
exit broken == 0 ? 0 : 1
