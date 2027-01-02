function save_fig(fig, file)
%SAVE_FIG Export a figure as PNG (110 dpi) and close it.
theme(fig, "light");   % same look whatever the desktop theme is (R2025a or later)
exportgraphics(fig, file, "Resolution", 110);
close(fig);
end
