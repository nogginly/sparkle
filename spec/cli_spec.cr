require "./spec_helper"
require "./spec_helper"
describe "the sparkle command" do
  it "ends quietly when whatever reads its output stops" do
    command = File.join(ROOT, "bin", "sparkle")
    File.exists?(command) || pending!("bin/sparkle is not built")
    reader, writer = IO.pipe
    reader.close
    err = IO::Memory.new
    status = Process.run(command, ["caps", File.join(ROOT, "examples", "accessors")], output: writer, error: err)
    err.to_s.should eq ""
    status.exit_code.should eq 141
  ensure
    writer.try &.close
  end
end
