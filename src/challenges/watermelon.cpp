#include <iostream>
#include <print>

// Code: 4A
// Name: Watermelon
// Link: https://codeforces.com/problemset/problem/4/A

int main() {
    int input;
    std::cin >> input;

    if (input > 2 && input % 2 == 0)
        std::println("YES");

    else
        std::println("NO");
}
