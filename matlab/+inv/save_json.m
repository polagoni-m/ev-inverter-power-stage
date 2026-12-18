function save_json(file, s)
%SAVE_JSON Write a struct as pretty-printed JSON.
fid = fopen(file, "w"); fprintf(fid, "%s\n", jsonencode(s, "PrettyPrint", true)); fclose(fid);
end
