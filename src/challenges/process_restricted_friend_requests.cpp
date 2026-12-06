#include <print>
#include <unordered_map>
#include <vector>

// STATUS: The Algorithm Works but Fails on Time.

// Code: 2076
// Name: Process Restricted Friend Requests
// Link: https://leetcode.com/problems/process-restricted-friend-requests

struct DisjointSet {
    std::unordered_map<int, int> people;

    void make(int person) {
        if (this->people.find(person) != this->people.end()) return;
        this->people[person] = person;
    }

    int find(int person) {
        if (this->people.find(person) == this->people.end()) return person;
        auto root = find(this->people[person]);
        this->people[person] = root;
        return root;
    }

    void join(int me, int you) {
        me = find(me);
        you = find(you);

        // Already in same set
        if (me == you) return;
        this->people[you] = me;
    }
};

class Solution {
   public:
    std::vector<bool> friendRequests(int n, std::vector<std::vector<int>>& restrictions,
                                     std::vector<std::vector<int>>& requests) {
        std::vector<bool> result;
        DisjointSet ds;

        std::unordered_map<int, std::vector<int>> blocked;
        for (auto restriction : restrictions) {
            auto p = restriction[0];
            auto q = restriction[1];
            blocked[p].push_back(q);
            blocked[q].push_back(p);
        }

        for (auto request : requests) {
            auto u = request[0];
            auto v = request[1];

            auto x = ds.find(u);
            auto y = ds.find(v);

            bool can_merge = true;

            // Already Connected
            if (x == y) {
                result.push_back(true);
                goto next;
            }

            for (int a = 0; a < n && can_merge; ++a) {
                if (ds.find(a) != x) continue;
                for (int b : blocked[a]) {
                    if (ds.find(b) == y) {
                        can_merge = false;
                        break;
                    }
                }
            }

            if (can_merge) {
                ds.join(u, v);
                result.push_back(true);
                goto next;
            } else {
                result.push_back(false);
                goto next;
            }

        next:;
        };

        return result;
    }
};

int main() {
    Solution solution;
    std::vector<std::vector<int>> restrictions;
    std::vector<std::vector<int>> requests;
    std::vector<bool> result;
    int n;

    n = 3;
    restrictions = {{0, 1}};
    requests = {{0, 2}, {2, 1}};
    result = solution.friendRequests(n, restrictions, requests);

    std::print("[");
    for (size_t i = 0; i < result.size(); i++)
        std::print("{}{}", i ? ", " : "", static_cast<bool>(result[i]));
    std::println("]\n");

    n = 3;
    restrictions = {{0, 1}};
    requests = {{1, 2}, {0, 2}};
    result = solution.friendRequests(n, restrictions, requests);

    std::print("[");
    for (size_t i = 0; i < result.size(); i++)
        std::print("{}{}", i ? ", " : "", static_cast<bool>(result[i]));
    std::println("]\n");

    n = 5;
    restrictions = {{0, 1}, {1, 2}, {2, 3}};
    requests = {{0, 4}, {1, 2}, {3, 1}, {3, 4}};
    result = solution.friendRequests(n, restrictions, requests);

    std::print("[");
    for (size_t i = 0; i < result.size(); i++)
        std::print("{}{}", i ? ", " : "", static_cast<bool>(result[i]));
    std::println("]");
}
