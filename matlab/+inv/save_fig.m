function save_fig(fig, file)
%SAVE_FIG Export a figure as PNG (110 dpi) and close it.
exportgraphics(fig, file, "Resolution", 110);
close(fig);
end
