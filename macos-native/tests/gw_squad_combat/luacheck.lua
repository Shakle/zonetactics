local rc = 0
for i = 1, #arg do
  local f, e = loadfile(arg[i])
  if f then print("OK   " .. arg[i]) else print("FAIL " .. e); rc = 1 end
end
os.exit(rc)
