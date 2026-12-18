function r = root()
%ROOT Repository root folder.
r = string(fileparts(fileparts(fileparts(mfilename("fullpath")))));
end
