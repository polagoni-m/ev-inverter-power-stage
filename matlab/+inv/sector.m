function s = sector(a, b)
%SECTOR 60-degree sector (1..6) of a voltage vector, as foc_sector() in P1.
s = zeros(size(a));
for k = 1:numel(a)
    s60 = sqrt(3) * a(k);
    if b(k) > 0 || (b(k) == 0 && a(k) >= 0)
        if b(k) < s60 || (a(k) == 0 && b(k) == 0), s(k) = 1;
        elseif b(k) <= -s60, s(k) = 3;
        else, s(k) = 2; end
    else
        if b(k) > s60, s(k) = 4;
        elseif b(k) >= -s60, s(k) = 6;
        else, s(k) = 5; end
    end
end
end
